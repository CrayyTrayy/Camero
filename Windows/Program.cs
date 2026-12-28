using System.Threading.Channels;
using System.Diagnostics;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.WebSockets;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using QRCoder;

if(args.Contains("--usb")||args.Length==0){
    if(args.Length==0)Camera.FreeConsole();
    Desktop.Start();return;
}
if(args.Contains("--devices")){
 using var deadline=new CancellationTokenSource(4000);
 var ids=await AppleMux.Devices(deadline.Token);
 Console.WriteLine($"Apple USB devices: {ids.Length}");
 foreach(int id in ids){
   using var c=new System.Net.Sockets.TcpClient();
   try{await AppleMux.Open(c,id,deadline.Token); Console.WriteLine("Camero port 18765 open");}
   catch(Exception){Console.WriteLine("Camero port unavailable");}
 }
 return;
}
if(args.Contains("--test")){
 var h=Camera.scCreateCamera(3840,2160,60);
 if(h==0) throw new Exception("Camera busy");
 const int size=3840*2160;
 var input=new byte[4*size+1];var output=new byte[size*3];
 input[1]=255;
 if(!PixelConverter.Convert(input,input.Length,output,3840,2160)||output[2]!=255||output[0]!=0)throw new Exception("RGBA");
 Array.Fill(input,(byte)128);
 for(byte mode=1;mode<=4;mode++){
 input[0]=mode;
 if(!PixelConverter.Convert(input,1+size*3/2,output,3840,2160)||output[^1]<120||output[^1]>140)throw new Exception("YUV");
 }
 var timer=Stopwatch.StartNew();
 for(int i=0;i<121;i++){
 PixelConverter.Convert(input,1+size*3/2,output,3840,2160);
 Camera.scSendFrame(h,output);
 }
 Console.WriteLine($"3840x2160 synthetic: {120/timer.Elapsed.TotalSeconds:F1} fps");
 Camera.scDeleteCamera(h);
 Console.WriteLine("Camera OK");return;
}
var ips=NetworkInterface.GetAllNetworkInterfaces().Where(n=>n.OperationalStatus==OperationalStatus.Up)
.OrderByDescending(n=>n.GetIPProperties().GatewayAddresses.Count)
.SelectMany(n=>n.GetIPProperties().UnicastAddresses).Select(a=>a.Address)
.Where(a=>a.AddressFamily==System.Net.Sockets.AddressFamily.InterNetwork && !IPAddress.IsLoopback(a))
.Where(a=>{var b=a.GetAddressBytes();return b[0]==10||b[0]==192&&b[1]==168||b[0]==172&&b[1]>=16&&b[1]<=31;}).Distinct().ToArray();
var link=new Link();
var builder=WebApplication.CreateBuilder(args);
builder.Logging.ClearProviders();
builder.WebHost.ConfigureKestrel(k=>k.Listen(IPAddress.Loopback,18760));
var app=builder.Build();
var key=Convert.ToHexString(RandomNumberGenerator.GetBytes(16));
var page=new StreamReader(typeof(Camera).Assembly.GetManifestResourceStream("Camero.studio.html")!).ReadToEnd();
var payload=System.Text.Json.JsonSerializer.Serialize(new {v=1,hosts=ips.Select(a=>a.ToString()),secret=Convert.ToBase64String(link.Secret)});
using var data=QRCodeGenerator.GenerateQrCode(payload,QRCodeGenerator.ECCLevel.M);
var qr=new PngByteQRCode(data).GetGraphic(6);
app.UseWebSockets();

var busy=new SemaphoreSlim(1);
app.Run(async c=>{
 var r=c.Request;
 bool local=c.Connection.LocalPort==18760;
 if(local&&r.Host.Value!="127.0.0.1:18760"){c.Response.StatusCode=403;return;}
 c.Response.Headers.CacheControl="no-store";
 c.Response.Headers["X-Frame-Options"]="DENY";
 if(r.Path=="/"){c.Response.ContentType="text/html; charset=utf-8";await c.Response.WriteAsync(page);return;}
 if(r.Query["k"]!=key){c.Response.StatusCode=403;return;}
 if(r.Path=="/qr"){c.Response.ContentType="image/png";await c.Response.Body.WriteAsync(qr);return;}
 if(r.Path=="/status"){c.Response.ContentType="application/json";await c.Response.WriteAsync(link.Status);return;}
 if(!c.WebSockets.IsWebSocketRequest||r.Headers.Origin!=$"{r.Scheme}://{r.Host}"){c.Response.StatusCode=403;return;}
 using var ws=await c.WebSockets.AcceptWebSocketAsync();
 if(local&&r.Path=="/camera"){
 if(!await busy.WaitAsync(0))return;
 nint h=0;Direct? direct=null;
 try{
 var (width,height,fps)=r.Query["mode"].ToString() switch{
 "2160-60"=>(3840,2160,60),"2160-30"=>(3840,2160,30),
 "1080-60"=>(1920,1080,60),"1080-30"=>(1920,1080,30),
 "720-60"=>(1280,720,60),"720-30"=>(1280,720,30),_=>(0,0,0)};
 if(width==0)return;
 h=Camera.scCreateCamera(width,height,fps);if(h==0)return;
 direct=new Direct(link,h,width,height,fps);direct.Start();
 var buf=new byte[width*height*4+1];var pixels=new byte[width*height*3];
 while(ws.State==WebSocketState.Open){
 int n=0;WebSocketReceiveResult part;
 do{part=await ws.ReceiveAsync(new ArraySegment<byte>(buf,n,buf.Length-n),c.RequestAborted);
 if(part.MessageType==WebSocketMessageType.Text&&part.EndOfMessage&&part.Count==1){
    direct?.Dispose();direct=null;
    if(buf[0]==49){direct=new Direct(link,h,width,height,fps);direct.Start();}
    break;
 }
 if(part.MessageType!=WebSocketMessageType.Binary)return;n+=part.Count;}while(!part.EndOfMessage&&n<buf.Length);
 if(part.MessageType==WebSocketMessageType.Text)continue;
 if(direct!=null||!part.EndOfMessage||!PixelConverter.Convert(buf,n,pixels,width,height))return;
 Camera.scSendFrame(h,pixels); Interlocked.Increment(ref link.Delivered);
 await ws.SendAsync("ok"u8.ToArray(),WebSocketMessageType.Text,true,c.RequestAborted);
 }
 }finally{direct?.Dispose();if(h!=0)Camera.scDeleteCamera(h);busy.Release();}
 return;
 }
 if(r.Path!="/stream")return;
 var queue=Channel.CreateBounded<byte[]>(new BoundedChannelOptions(8){FullMode=BoundedChannelFullMode.DropOldest});
 using var done=CancellationTokenSource.CreateLinkedTokenSource(c.RequestAborted);
 if(Interlocked.Exchange(ref link.Viewer,queue) is {} old)old.Writer.TryComplete();
 var send=Task.Run(async()=>{
    try{await foreach(var frame in queue.Reader.ReadAllAsync(done.Token))
      await ws.SendAsync(frame,WebSocketMessageType.Binary,true,done.Token);}
    finally{ws.Abort();}
 });
 try{
    var msg=new byte[4096];
    while(ws.State==WebSocketState.Open){
       var p=await ws.ReceiveAsync(new ArraySegment<byte>(msg),done.Token);
       if(p.MessageType!=WebSocketMessageType.Text||!p.EndOfMessage)break;
       link.Control(msg[..p.Count]);
    }
 }finally{
    Interlocked.CompareExchange(ref link.Viewer,null,queue);
    done.Cancel();queue.Writer.TryComplete();try{await send;}catch{}
 }
});
await app.StartAsync();
foreach(var ip in ips)_=link.Wifi(ip,app.Lifetime.ApplicationStopping);
_=link.USB(app.Lifetime.ApplicationStopping);
var address="http://127.0.0.1:18760/#"+key;
Console.WriteLine("Camero | Ctrl+C to stop\n"+address);
if(!args.Contains("--headless"))Process.Start(new ProcessStartInfo(address){UseShellExecute=true});
await app.WaitForShutdownAsync();
static class Camera{
 [DllImport("kernel32.dll")]public static extern bool FreeConsole();
 [DllImport("CameroCamera.dll")]public static extern nint scCreateNV12(int w,int h,float fps);
 [DllImport("CameroCamera.dll",EntryPoint="scSendFrame")]public static extern void SendRaw(nint h,nint data);
 [DllImport("CameroCamera.dll")]public static extern nint scCreateCamera(int w,int h,float fps);
 [DllImport("CameroCamera.dll")]public static extern void scSendFrame(nint h,byte[] b);
 [DllImport("CameroCamera.dll")]public static extern void scDeleteCamera(nint h);
}



