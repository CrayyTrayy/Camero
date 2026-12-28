using System.Runtime.InteropServices;

static unsafe class PixelConverter
{
    [DllImport("libyuv")] static extern int ARGBToRAW(byte* src,int stride,byte* dst,int pitch,int w,int h);
    [DllImport("libyuv")] static extern int NV12ToRGB24(byte* y,int sy,byte* uv,int suv,byte* dst,int pitch,int w,int h);
    [DllImport("libyuv")] static extern int I420ToRGB24(byte* y,int sy,byte* u,int su,byte* v,int sv,byte* dst,int pitch,int w,int h);
    [DllImport("libyuv")] static extern int H420ToRGB24(byte* y,int sy,byte* u,int su,byte* v,int sv,byte* dst,int pitch,int w,int h);
    [DllImport("libyuv")] static extern int J420ToRGB24(byte* y,int sy,byte* u,int su,byte* v,int sv,byte* dst,int pitch,int w,int h);
    public static bool Convert(byte[] input,int length,byte[] bgr,int width,int height)
    {
        int area=width*height;
        byte format=input[0];
        if(length!=1+(format==0?area*4:area*3/2) || format>4 || bgr.Length!=area*3)return false;
        fixed(byte* src=input,dst=bgr)
        {
            int errors=0;
            nint source=(nint)(src+1),target=(nint)dst;
            int bands=height>=2160?4:2;
            Parallel.For(0,bands,i=>{
                int row=i*height/bands, rows=height/bands;
                int offset=row*width, pitch=width*3;
                byte* y=(byte*)source+offset;
                byte* u=(byte*)source+area+offset/4;
                byte* v=u+area/4;
                byte* d=(byte*)target+offset*3;
                int result=format switch{
                    0=>ARGBToRAW((byte*)source+offset*4,width*4,d,pitch,width,rows),
                    1=>NV12ToRGB24(y,width,(byte*)source+area+offset/2,width,d,pitch,width,rows),
                    2=>I420ToRGB24(y,width,u,width/2,v,width/2,d,pitch,width,rows),
                    3=>H420ToRGB24(y,width,u,width/2,v,width/2,d,pitch,width,rows),
                    _=>J420ToRGB24(y,width,u,width/2,v,width/2,d,pitch,width,rows)
                };
                if(result!=0)Interlocked.Increment(ref errors);
            });
            return errors==0;
        }
    }
}
