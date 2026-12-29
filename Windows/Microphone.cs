using System.Runtime.InteropServices;
using NAudio.Wave;
using NAudio.CoreAudioApi;
using NAudio.Wave.SampleProviders;
using System.Buffers.Binary;
using System.Threading.Channels;
using System.Text.Json;
namespace Camero;

sealed record MicOptions(int Gain=0,int Level=100,int Gate=-65,int Monitor=30,bool Enabled=false,string Target="");
sealed class Microphone:IDisposable {
 readonly DeferredWrite settings=new();
 readonly string path;
 public volatile MicOptions Options=new();
 public volatile float Peak;
 public volatile string Status="Очікування звуку", MonitorStatus="";
 public volatile bool Listen;
 long last=-10000;
 public bool Recent=>Environment.TickCount64-Interlocked.Read(ref last)<650;
 public string SaveError="";
 readonly Channel<(byte[]? data,int rate,long time)> queue=Channel.CreateBounded<(byte[]?,int,long)>(new BoundedChannelOptions(10){FullMode=BoundedChannelFullMode.DropOldest,SingleReader=true});
 readonly Task worker;
 public Microphone(string folder){
    path=Path.Combine(folder,"microphone.json");
    try{Options=JsonSerializer.Deserialize<MicOptions>(File.ReadAllText(path))??new();}catch{}
    worker=Task.Run(Pump);
 }
 public void Set(MicOptions value){
    Options=value;
    settings.Schedule(()=>{try{File.WriteAllText(path,JsonSerializer.Serialize(value));SaveError="";}catch{SaveError="Не вдалося зберегти налаштування";}});
    queue.Writer.TryWrite((null,0,0));
 }
 public void Stop(){Interlocked.Exchange(ref last,-10000);Peak=0;queue.Writer.TryWrite((null,-1,0));}
 public void Dispose(){settings.Dispose();queue.Writer.TryComplete();worker.Wait(1500);}
 public static bool VB(string name)=>name.Contains("CABLE Input",StringComparison.OrdinalIgnoreCase)||name.Contains("VB-Audio Virtual Cable",StringComparison.OrdinalIgnoreCase);
 public static bool HasCapture(){
    using var e=new MMDeviceEnumerator();
    foreach(var d in e.EnumerateAudioEndPoints(DataFlow.Capture,DeviceState.Active))
        using(d)if(VB(d.FriendlyName)||d.FriendlyName.Contains("CABLE Output",StringComparison.OrdinalIgnoreCase))return true;
    return false;
 }
 static bool Steam(string name)=>name.Contains("Steam Streaming Microphone",StringComparison.OrdinalIgnoreCase);
 static bool Cable(string name)=>Steam(name)||VB(name)||name.Contains("Virtual Audio Cable",StringComparison.OrdinalIgnoreCase);
 public static List<(string id,string name)> Devices(){
    var result=new List<(string,string)>();
    using var e=new MMDeviceEnumerator();
    foreach(var d in e.EnumerateAudioEndPoints(DataFlow.Render,DeviceState.Active)){
        using(d)if(Cable(d.FriendlyName))result.Add((d.ID,d.FriendlyName));
    }
    return result;
 }
 double envelope,gate=1,limiter=1,prior,hp;
 int hold;
 public void Receive(byte[] packet){
    if(packet.Length<7||packet.Length>65541||packet.Length%2==0)return;
    int sr=BinaryPrimitives.ReadInt32BigEndian(packet.AsSpan(1));
    if(sr<8000||sr>96000)return;
    var opts=Options;
    double gain=Math.Pow(10,Math.Clamp(opts.Gain,-12,30)/20d);
    double threshold=opts.Gate<=-65?0:Math.Pow(10,opts.Gate/20d);
    double release=Math.Exp(-1/(sr*.14)),attack=Math.Exp(-1/(sr*.002)),peak=0;
    double highPass=Math.Exp(-2*Math.PI*65/sr);
    double level=Math.Clamp(opts.Level,0,100)*.01;
    var samples=MemoryMarshal.Cast<byte,short>(packet.AsSpan(5));
    foreach(ref short s in samples){
        double sample=s/32768d;
        hp=highPass*(hp+sample-prior);prior=sample;
        double x=hp*gain;
        envelope=Math.Max(Math.Abs(x),envelope*release);
        if(envelope>=threshold)hold=sr/6;
        if(hold>0){hold--;gate=1-(1-gate)*attack;}
        else gate=0.08+(gate-0.08)*release;
        double raw=x*gate*level;
        double safe=.88/Math.Max(.88,Math.Abs(raw));
        limiter=Math.Min(safe,1-(1-limiter)*release);
        double y=raw*limiter;
        peak=Math.Max(peak,Math.Abs(y));s=(short)(y*32767);
    }
    long now=Environment.TickCount64;Interlocked.Exchange(ref last,now);
    Peak=(float)Math.Max(peak,Peak*.90);
    if(opts.Enabled||Listen)queue.Writer.TryWrite((packet,sr,now));
 }
 sealed class Output:IDisposable{
    public readonly BufferedWaveProvider Buffer;
    readonly MMDevice device;
    readonly WasapiOut player;
    readonly VolumeSampleProvider volume;
    public readonly string Name;
    public Output(int rate,string? id){
        using var e=new MMDeviceEnumerator();
        device=id==null?e.GetDefaultAudioEndpoint(DataFlow.Render,Role.Multimedia):e.GetDevice(id);
        try{
            Name=device.FriendlyName;
            if(id==null?Cable(Name):!Cable(Name))throw new InvalidOperationException("Перевірте пристрій виводу");
            bool mono=Steam(Name);
            Buffer=new BufferedWaveProvider(new WaveFormat(rate,16,1)){BufferDuration=TimeSpan.FromMilliseconds(360),DiscardOnBufferOverflow=true};
            ISampleProvider source=Buffer.ToSampleProvider();
            if(mono&&rate!=44100)source=new WdlResamplingSampleProvider(source,44100);
            volume=new VolumeSampleProvider(source);
            player=new WasapiOut(device,mono?AudioClientShareMode.Exclusive:AudioClientShareMode.Shared,true,mono?40:25);
            player.Init(new SampleToWaveProvider16(volume));
        }catch{player?.Dispose();device.Dispose();throw;}
    }
    bool started;
    public void Feed(byte[] b,int level){
        volume.Volume=level/100f;
        if(Buffer.BufferedDuration.TotalMilliseconds>260){
            // Keep recent speech instead of clearing the entire audio queue.
            int n=(int)(Buffer.WaveFormat.AverageBytesPerSecond*.100)&~1;
            Buffer.Read(new byte[n],0,n);
        }
        Buffer.AddSamples(b,5,b.Length-5);
        if(!started){if(Buffer.BufferedDuration.TotalMilliseconds>=95){player.Play();started=true;}}
        else if(player.PlaybackState==PlaybackState.Stopped)throw new IOException("Аудіопристрій від’єднано");
    }
    public void Dispose(){try{player.Dispose();}finally{device.Dispose();}}
 }
 async Task Pump(){
    Output? cable=null,monitor=null;
    int rate=0;string target="";long retry=0;
    try{
        await foreach(var item in queue.Reader.ReadAllAsync()){
            var o=Options;
            bool reset=item.rate<0||item.rate>0&&rate!=item.rate;
            if(reset||!o.Enabled||target!=o.Target){
                cable?.Dispose();cable=null;retry=0;
                Status=o.Enabled?"Очікування звуку":"Вимкнено";
            }
            if(reset||!Listen){monitor?.Dispose();monitor=null;if(item.data==null)MonitorStatus="";}
            if(item.data==null)continue;
            rate=item.rate;target=o.Target;
            if(Environment.TickCount64-item.time>300)continue;
            if(o.Enabled&&Environment.TickCount64>=retry){
                try{
                    if(cable==null){
                        var id=target.Length==0?Devices().OrderBy(x=>Steam(x.name)).FirstOrDefault().id:target;
                        if(string.IsNullOrEmpty(id))throw new InvalidOperationException("Немає віртуального кабелю");
                        cable=new Output(rate,id);
                    }
                    cable.Feed(item.data,100);
                    Status=Steam(cable.Name)?"Вхід: Steam Streaming Microphone":VB(cable.Name)?"Discord · CABLE Output":"Вихід: "+cable.Name;
                }catch(Exception ex){Status="Кабель недоступний · "+ex.Message;cable?.Dispose();cable=null;retry=Environment.TickCount64+3000;}
            }
            if(Listen){
                try{monitor??=new Output(rate,null);monitor.Feed(item.data,o.Monitor);MonitorStatus="";}
                catch(Exception ex){MonitorStatus=ex.Message;Listen=false;monitor?.Dispose();monitor=null;}
            }
        }
    }finally{cable?.Dispose();monitor?.Dispose();}
 }
 public void ToggleMonitor(){Listen=!Listen;queue.Writer.TryWrite((null,0,0));}
}
