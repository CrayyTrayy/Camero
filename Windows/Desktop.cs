using System.Buffers.Binary;
using System.Runtime.InteropServices;
using System.Text.Json;
using NAudio.Wave;
namespace Camero;
sealed class Settings {
 public int height{get;set;}=1080;
 public int fps{get;set;}=60;
 public string lens{get;set;}="back";
 public bool mic{get;set;}=true;
 public double bitrate{get;set;}=16;
 public double zoom{get;set;}=1;
 public double focus{get;set;}=.5;
 public double bias{get;set;}
 public double iso{get;set;}=100;
 public double shutter{get;set;}=120;
 public double kelvin{get;set;}=5000;
 public HashSet<string> autoKeys{get;set;}=["bitrate","focus","bias","iso","shutter","kelvin"];
 public double Get(string key)=>(double)GetType().GetProperty(key)!.GetValue(this)!;
 public void Set(string key,double v)=>GetType().GetProperty(key)!.SetValue(this,v);
}
sealed class StudioViewModel:IDisposable {
 internal readonly Link link=new();
 public Settings S=new();
 public int Route;
 public bool Fast=true,Enabled=true;
 public string Address="",issue="";
 public volatile byte[]? Frame,Drawing;
 public Action? OnFrame;
 int pendingPreview;
 void PublishPreview(byte[] pixels){
    Frame=pixels;
    if(Interlocked.Exchange(ref pendingPreview,1)!=0)return;
    if(!ui.TryEnqueue(()=>{
        Interlocked.Exchange(ref pendingPreview,0);
        if(!closed)OnFrame?.Invoke();
    }))Interlocked.Exchange(ref pendingPreview,0);
 }
 public volatile bool show=true;
 public readonly Microphone Mic;
 public bool Recording=>record!=null;
 public Action? Refresh;
 static readonly CameraModes Modes=new((1 << 18) - 1); // Validate known values independently of phone capabilities.
 Direct? output; nint camera;
 public bool Mirror{get;private set;}
 public void SetMirror(bool value){
    Mirror=value;
    if(output!=null)output.Mirror=value;
    SavePreferences();
 }
 int width,height,sourceFps,outHeight,outFps;
 bool outFast;
 long lastReader=-10000;
 public string FormatNotice {
    get {
        if(camera==0)return "";
        if(Camera.scIsConnected(camera))lastReader=Environment.TickCount64;
        return outHeight==S.height&&outFps==S.fps&&outFast==Fast?"":$"Формат відкритої камери: {outHeight}p · {outFps} · {(outFast?"NV12":"RGB24")}. Для нового формату закрийте джерело й перезапустіть вихід.";
    }
 }

 CancellationTokenSource stop=new();
 Task connections=Task.CompletedTask;
 readonly string folder=Environment.GetCommandLineArgs().Contains("--screens")?Path.Combine(Path.GetTempPath(),"Camero-"+Guid.NewGuid()):Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"Camero");
 readonly Microsoft.UI.Dispatching.DispatcherQueue ui=Microsoft.UI.Dispatching.DispatcherQueue.GetForCurrentThread();
 public StudioViewModel(){
    Directory.CreateDirectory(folder);
    Mic=new Microphone(folder);
    link.Audio=b=>{if(S.mic)Mic.Receive(b);};
    link.AudioStop=Mic.Stop;
    link.Media=Write;
    link.LensesChanged+=()=>ui.TryEnqueue(()=>{
        if(closed)return;
        if(FitLens())Apply();
        Refresh?.Invoke();
    });
    link.Remote=data=>ui.TryEnqueue(()=>{
        try{var next=JsonSerializer.Deserialize<Settings>(data);
         if(next==null||next.autoKeys==null||next.height is not (720 or 1080 or 2160)||next.fps is not (30 or 60))return;
         Modes.Fit(next);
         bool resize=next.height!=S.height||next.fps!=S.fps;S=next;if(resize)Restart();else Apply();Refresh?.Invoke();
        }catch(JsonException){}
    });
    try{var lines=File.ReadAllLines(Path.Combine(folder,"prefs"));
        Mirror=lines.Length>5&&bool.TryParse(lines[5],out var mirror)&&mirror;Route=int.Parse(lines[0]);Address=lines[1];Fast=bool.Parse(lines[2]);show=lines.Length<5||bool.Parse(lines[4]);S=JsonSerializer.Deserialize<Settings>(lines[3])??new();
    }catch{}
 }
 public void Preset(int i,bool save){
    string path=Path.Combine(folder,$"preset{i}.json");
    try{
     if(save)File.WriteAllText(path,JsonSerializer.Serialize(S));
     else {if(!File.Exists(path)){issue="Профіль порожній";return;} S=JsonSerializer.Deserialize<Settings>(File.ReadAllText(path))!;Restart();}
     issue=save?"Збережено":"Застосовано";Refresh?.Invoke();
    }catch(Exception e){issue=e.Message;}
 }
 readonly DeferredWrite preferences=new();
 public bool FitLens(){
    int available=link.AvailableLenses;
    int index=Array.IndexOf(CameraModes.Lenses,S.lens);
    if(index>=0&&(available&(1<<index))!=0)return false;
    S.lens=(available&1)!=0?"back":(available&2)!=0?"wide":"front";
    return true;
 }
 public void Apply(){
    FitLens();
    if(!S.mic)Mic.Stop();
    link.Control(JsonSerializer.SerializeToUtf8Bytes(S));
    SavePreferences();
 }
 void SavePreferences(){
    var lines=new[]{Route.ToString(),Address,Fast.ToString(),JsonSerializer.Serialize(S),show.ToString(),Mirror.ToString()};
    preferences.Schedule(()=>{try{File.WriteAllLines(Path.Combine(folder,"prefs"),lines);}catch(Exception e){issue=e.Message;}});
 }
 public void Connect(){
    var old=stop;old.Cancel();stop=new();var ct=stop.Token;var last=connections;
    connections=Task.Run(async()=>{try{await last;}catch{}finally{old.Dispose();}
        if(!ct.IsCancellationRequested)await link.Run(Route,Address,ct);});
    Apply();
 }
 Task retiring=Task.CompletedTask;
 int revision;
 bool closed;
 public async void Restart(){
    Modes.Fit(S);FitLens();
    if(closed)return;
    var ticket=++revision;
    if(output!=null && (!Enabled || height!=S.height || sourceFps!=S.fps || outFast!=Fast || outHeight!=S.height || outFps!=S.fps)){
        var old=output;output=null;
        retiring=Task.Run(old.Dispose);
    }
    try{await retiring;}catch(Exception ex){issue=ex.Message;}
    if(closed||ticket!=revision)return;
    if(!Enabled){Stop();Apply();return;}
    try{
        // An open DirectShow pin cannot change its allocator or media type in place.
        bool requestedChange=outHeight!=S.height||outFps!=S.fps||outFast!=Fast;
        bool keep=camera!=0 && (!requestedChange || Camera.scIsConnected(camera) || Environment.TickCount64-lastReader<5000);
        if(keep && output!=null && height==S.height && sourceFps==S.fps){Apply();return;}
        output?.Dispose();output=null;Frame=null;
        if(!keep){
            Stop();outHeight=S.height;outFps=S.fps;outFast=Fast;
            int ow=outHeight*16/9;
            camera=outFast?Camera.scCreateNV12(ow,outHeight,outFps):Camera.scCreateCamera(ow,outHeight,outFps);
            if(camera==0){issue="Закрийте інші джерела Camero Camera";Enabled=false;Apply();return;}
        }
        height=S.height;width=height*16/9;sourceFps=S.fps;
        output=new Direct(link,camera,width,height,sourceFps,outHeight*16/9,outHeight,outFast,Preview){Mirror=this.Mirror};
        output.Start();Apply();
    }catch(Exception e){issue=e.Message;Enabled=false;Stop();}
 }
 void Stop(){output?.Dispose();output=null;if(camera!=0)Camera.scDeleteCamera(camera);camera=0;lastReader=-10000;Frame=null;}
 public void Dispose(){closed=true;stop.Cancel();try{retiring.Wait();}catch(AggregateException){}Stop();preferences.Dispose();Mic.Dispose();EndRecord();}
 readonly object sync=new();
 FileStream? record;
 WaveFileWriter? wav;
 bool started;
 string file="";
 public void ToggleRecord(){
    if(Recording){EndRecord();return;}
    if(link.Connected==""){issue="Спочатку підключіть телефон";return;}
    lock(sync){
      try{var movies=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyVideos),"Camero");
       Directory.CreateDirectory(movies);file=Path.Combine(movies,DateTime.Now.ToString("yyyyMMdd-HHmmss-fff"));
       started=false;record=new FileStream(file+".h264",FileMode.CreateNew,FileAccess.Write,FileShare.Read,262144,true);issue="Запис · "+movies;
      }catch(Exception e){issue=e.Message;}
    }
 }
 void EndRecord(){lock(sync){record?.Dispose();record=null;wav?.Dispose();wav=null;issue=started?"Збережено · "+file:"";}}
 void Write(byte[] b){
    if(record==null)return;
    lock(sync)try{
        if(record==null)return;if(b[0]==1)started=true;if(!started)return;
        if(b[0]==3&&b.Length>5){
           int sr=BinaryPrimitives.ReadInt32BigEndian(b.AsSpan(1));if(sr<8000||sr>96000)return;
           wav??=new WaveFileWriter(file+".wav",new WaveFormat(sr,16,1));wav.Write(b,5,b.Length-5);
        }else if(b[0]!=3)record.Write(b,1,b.Length-1);
    }catch(Exception e){EndRecord();issue=e.Message;}
 }
    [DllImport("libyuv")]static extern unsafe int NV12Scale(byte* y,int sy,byte* uv,int suv,int w,int h,byte* dest,int dy,byte* duv,int stride,int dw,int dh,int filter);
    [DllImport("libyuv")]static extern unsafe int NV12ToARGB(byte* y,int sy,byte* uv,int suv,nint d,int stride,int w,int h);
    readonly byte[] small=new byte[960*540*3/2];
    readonly byte[][] ring=[new byte[960*540*4],new byte[960*540*4],new byte[960*540*4]];int slot;
    unsafe void Preview(byte[] yuv){
        if(!show)return;
        fixed(byte* src=yuv,dst=small){
            if(NV12Scale(src+1,width,src+1+width*height,width,width,height,dst,960,dst+960*540,960,960,540,0)!=0)return;

            var pixels=ring[slot++%3];if(ReferenceEquals(pixels,Drawing))return;
            fixed(byte* b=pixels)NV12ToARGB(dst,960,dst+960*540,960,(nint)b,3840,960,540);
            PublishPreview(pixels);
        }
    }
}
