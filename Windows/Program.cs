using System.Runtime.InteropServices;
namespace Camero;
public partial class App:Microsoft.UI.Xaml.Application{
 MainWindow? window;
 public App(){InitializeComponent();}
 protected override void OnLaunched(Microsoft.UI.Xaml.LaunchActivatedEventArgs args){window=new MainWindow();window.Activate();}
}
static class Camera{
 [DllImport("CameroCamera.dll")][return:MarshalAs(UnmanagedType.I1)]public static extern bool scIsConnected(nint h);
 [DllImport("kernel32.dll")]public static extern bool FreeConsole();
 [DllImport("CameroCamera.dll")]public static extern nint scCreateNV12(int w,int h,float fps);
 [DllImport("CameroCamera.dll",EntryPoint="scSendFrame")]public static extern void SendRaw(nint h,nint data);
 [DllImport("CameroCamera.dll")]public static extern nint scCreateCamera(int w,int h,float fps);
 [DllImport("CameroCamera.dll")]public static extern void scSendFrame(nint h,byte[] b);
 [DllImport("CameroCamera.dll")]public static extern void scDeleteCamera(nint h);
}




