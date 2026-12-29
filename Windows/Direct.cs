using Camero;
using System.Runtime.InteropServices;
using System.Threading.Channels;
sealed class Direct(Link link,nint camera,int w,int h,int fps,int ow,int oh,bool nv12=false,Action<byte[]>? preview=null): IDisposable
{
    [DllImport("CameroDecode.dll")]static extern int OpenDecoder(int width,int height,int fps,int gpu,out nint decoder);
    [DllImport("CameroDecode.dll")]static extern int Decode(nint decoder,byte[] packet,int count,byte[] output);
    [DllImport("CameroDecode.dll")]static extern void CloseDecoder(nint decoder);
    readonly Channel<byte[]> frames=Channel.CreateBounded<byte[]>(new BoundedChannelOptions(8){FullMode=BoundedChannelFullMode.DropOldest});
    volatile bool stopping;
    Task? worker;
    public void Start(){
        link.DecoderError="";
        Initialize();link.DirectFrames=frames;
        worker=Task.Factory.StartNew(Run,TaskCreationOptions.LongRunning);
    }
    readonly System.Collections.Concurrent.ConcurrentQueue<byte[]> pool=new();
    Channel<byte[]> ready=null!;
    void Initialize()=>ready=Channel.CreateBounded<byte[]>(new BoundedChannelOptions(nv12?2:1){FullMode=BoundedChannelFullMode.DropOldest},b=>pool.Enqueue(b));
    [DllImport("libyuv")]static extern unsafe int NV12Scale(byte* y,int sy,byte* uv,int suv,int w,int h,byte* dest,int dy,byte* duv,int stride,int dw,int dh,int filter);
    [DllImport("libyuv")]static extern unsafe int NV12ToI420Rotate(byte* y,int sy,byte* uv,int suv,byte* dy,int ys,byte* u,int us,byte* v,int vs,int width,int height,int rotation);
    [DllImport("libyuv")]static extern unsafe int I420ToNV12(byte* y,int sy,byte* u,int su,byte* v,int sv,byte* dy,int dys,byte* uv,int duvs,int width,int height);
    public volatile bool Mirror;
    byte[]? reflected;
    [DllImport("libyuv",CallingConvention=CallingConvention.Cdecl)]
    static extern unsafe int NV12Mirror(byte* y,int sy,byte* uv,int suv,byte* dy,int stride,byte* duv,int strideUV,int width,int height);
    internal static unsafe void Reflect(byte[] source,byte[] destination,int width,int height){
        int n=checked(width*height);
        if(width<=0||height<=0||(width&1)!=0||(height&1)!=0||source==destination||
            source.Length<1L+n+n/2||destination.Length<1L+n+n/2)throw new ArgumentException("NV12");
        destination[0]=source[0];
        fixed(byte* src=source,dst=destination){
            if(NV12Mirror(src+1,width,src+1+n,width,dst+1,width,dst+1+n,width,width,height)!=0)
                throw new InvalidOperationException("NV12Mirror");
        }
    }
    byte[]? reduced,planar,oriented;
    unsafe byte[] Rotate(byte[] src,int angle){
        if(angle is not (90 or 180 or 270))return src;
        bool portrait=angle!=180;
        int dw=portrait?(h*h/w)&~3:w,offset=(w-dw)/2;
        int sw=portrait?h:w,sh=portrait?dw:h,n=sw*sh;
        if(oriented==null){
            oriented=new byte[src.Length];oriented[0]=1;
            planar=new byte[src.Length];reduced=new byte[h*h*3/2];
        }
        fixed(byte* a=src,b=reduced,c=planar,d=oriented){
            byte* input=a+1;
            if(portrait){
                if(NV12Scale(input,w,input+w*h,w,w,h,b,sw,b+n,sw,sw,sh,2)!=0)return src;
                input=b;
            }
            if(NV12ToI420Rotate(input,sw,input+n,sw,c,dw,c+n,dw/2,c+n+n/4,dw/2,sw,sh,angle)!=0)return src;
            if(portrait && lastAngle==180 || lastAngle==0){
                new Span<byte>(d+1,w*h).Fill(16);new Span<byte>(d+1+w*h,w*h/2).Fill(128);
            }
            lastAngle=angle;
            return I420ToNV12(c,dw,c+n,dw/2,c+n+n/4,dw/2,d+1+offset,w,d+1+w*h+offset,w,dw,h)==0?oriented:src;
        }
    }
    int lastAngle;
    unsafe void Deliver(){
        byte[]? crop=null;
        byte[] output=new byte[nv12?ow*oh*3/2:ow*oh*3];
        byte[]? scaled=w==ow&&h==oh?null:new byte[1+ow*oh*3/2];
        if(nv12){Array.Fill(output,(byte)16,0,ow*oh);Array.Fill(output,(byte)128,ow*oh,ow*oh/2);}
        
        bool black=false;
        while(true){
            using var timeout=new CancellationTokenSource(1800);
            try{
                if(!ready.Reader.WaitToReadAsync(timeout.Token).AsTask().GetAwaiter().GetResult())break;
                if(!ready.Reader.TryRead(out var yuv))continue;
                var original=yuv;
                var m=link.Live;var scale=Math.Clamp(m.GetValueOrDefault("scale",1),1,2.5);
                if(scale>1.02){
                    crop??=new byte[yuv.Length];crop[0]=1;
                    int cw=(int)(w/scale)&~1,ch=(int)(h/scale)&~1;
                    int x=Math.Clamp((int)(m.GetValueOrDefault("x",.5)*w)-cw/2,0,w-cw)&~1;
                    int y=Math.Clamp((int)(m.GetValueOrDefault("y",.5)*h)-ch/2,0,h-ch)&~1;
                    fixed(byte* p=yuv,d=crop)if(NV12Scale(p+1+y*w+x,w,p+1+w*h+y/2*w+x,w,cw,ch,d+1,w,d+1+w*h,w,w,h,2)==0)yuv=crop;
                }
                yuv=Rotate(yuv,(int)m.GetValueOrDefault("rotation"));
                if(Mirror){
                    reflected??=new byte[1+w*h*3/2];
                    Reflect(yuv,reflected,w,h);
                    yuv=reflected;
                }
                var send=yuv;
                if(scaled!=null){
                    scaled[0]=1;
                    fixed(byte* src=yuv,dst=scaled){
                        if(NV12Scale(src+1,w,src+1+w*h,w,w,h,dst+1,ow,dst+1+ow*oh,ow,ow,oh,2)!=0){
                            link.DecoderError="Помилка масштабування виходу";pool.Enqueue(original);continue;
                        }
                    }
                    send=scaled;
                }
                if(nv12){
                    fixed(byte* p=send)Camera.SendRaw(camera,(nint)(p+1));
                }else if(PixelConverter.Convert(send,send.Length,output,ow,oh)) Camera.scSendFrame(camera,output);
                if(preview!=null){
                    
                    preview(yuv);
                }
                pool.Enqueue(original);
                black=false;
                link.OutputGap.Mark();Interlocked.Increment(ref link.Delivered);
                link.DecoderError="";
            }catch(OperationCanceledException){
                if(!black){if(!nv12)Array.Clear(output);Camera.scSendFrame(camera,output);black=true;}
            }
        }
    }
    void Run(){
        nint decoder=0;
        var deliver=Task.Factory.StartNew(Deliver,TaskCreationOptions.LongRunning);
        try{
            bool gpu=Environment.GetEnvironmentVariable("CAMERO_CPU")!="1";
            int status=OpenDecoder(w,h,fps,gpu?1:0,out decoder);
            if(status<0&&gpu){gpu=false;status=OpenDecoder(w,h,fps,0,out decoder);}
            link.Engine=gpu?"D3D11VA":"CPU";
            if(status<0)throw new COMException("OpenDecoder",status);
            bool needKey=true;
            byte[] Allocate(){var b=new byte[w*h*3/2+1];b[0]=1;return b;}
            byte[] yuv=Allocate();
            while(!stopping&&frames.Reader.WaitToReadAsync().AsTask().GetAwaiter().GetResult()){
                if(!frames.Reader.TryRead(out var packet)||packet.Length<6)continue;
                if(needKey&&packet[0]!=1)continue;
                needKey=false;
                status=Decode(decoder,packet,packet.Length,yuv);
                if(status<0&&gpu){
                    CloseDecoder(decoder);decoder=0;gpu=false;needKey=true;link.Engine="CPU";
                    status=OpenDecoder(w,h,fps,0,out decoder);
                    if(status<0)throw new COMException("CPU",status);
                    continue;
                }
                if(status<0){link.DecoderError=$"H.264 0x{status:X8}";needKey=true;continue;}
                if(status==0){
                    link.DecodeGap.Mark();Interlocked.Increment(ref link.Decoded);ready.Writer.TryWrite(yuv);
                    yuv=pool.TryDequeue(out var slot)?slot:Allocate();
                }
            }
        }catch(Exception ex){link.DecoderError=$"{ex.Message} 0x{ex.HResult:X8}";}
        finally{if(decoder!=0)CloseDecoder(decoder);ready.Writer.TryComplete();deliver.Wait();}
    }
    public void Dispose(){
        Interlocked.CompareExchange(ref link.DirectFrames,null,frames);
        stopping=true;frames.Writer.TryComplete();worker?.Wait();
        link.DecoderError="";
    }
}




