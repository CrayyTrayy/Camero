using System.Runtime.InteropServices;
using System.Diagnostics;

if(args.Contains("--discover")){
 var peers=await Discovery.Find("",CancellationToken.None);
 Console.WriteLine($"Camero Wi-Fi Bonjour devices: {peers.Length}");
 foreach(var ip in peers)Console.WriteLine(ip);
 return;
}
if(args.Contains("--devices")){
 try{
 using var deadline=new CancellationTokenSource(4000);
 var ids=await AppleMux.Devices(deadline.Token);
 Console.WriteLine($"Apple USB devices: {ids.Length}");
 foreach(int id in ids){
   using var c=new System.Net.Sockets.TcpClient();
   try{await AppleMux.Open(c,id,deadline.Token); Console.WriteLine("Camero port 18765 open");}
   catch(Exception){Console.WriteLine("Camero port unavailable");}
 }

 }catch(Exception ex){Console.Error.WriteLine("Apple USB unavailable: "+ex.Message);Environment.ExitCode=2;}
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
if(args.Length==0)Camera.FreeConsole();
Desktop.Start();
static class Camera{
 [DllImport("kernel32.dll")]public static extern bool FreeConsole();
 [DllImport("CameroCamera.dll")]public static extern nint scCreateNV12(int w,int h,float fps);
 [DllImport("CameroCamera.dll",EntryPoint="scSendFrame")]public static extern void SendRaw(nint h,nint data);
 [DllImport("CameroCamera.dll")]public static extern nint scCreateCamera(int w,int h,float fps);
 [DllImport("CameroCamera.dll")]public static extern void scSendFrame(nint h,byte[] b);
 [DllImport("CameroCamera.dll")]public static extern void scDeleteCamera(nint h);
}




