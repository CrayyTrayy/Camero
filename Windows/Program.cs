using System.Runtime.InteropServices;
namespace Camero;
public partial class App:Microsoft.UI.Xaml.Application{
 MainWindow? window;
 public App(){InitializeComponent();}
 const string Instance=@"Local\Camero.Studio.3d4419d6";
 Mutex? instance;
 EventWaitHandle? show;
 RegisteredWaitHandle? activation;
 protected override void OnLaunched(Microsoft.UI.Xaml.LaunchActivatedEventArgs args){
    try{
        // Create the signal first so a second launch during startup is not lost.
        show=new EventWaitHandle(false,EventResetMode.AutoReset,Instance+".Show");
        instance=new Mutex(false,Instance,out bool first);
        if(!first){
            show.Set();show.Dispose();instance.Dispose();Exit();return;
        }
    }catch(UnauthorizedAccessException){Exit();return;}
    var main=new MainWindow();window=main;
    var queue=main.DispatcherQueue;
    activation=ThreadPool.RegisterWaitForSingleObject(show,(_,_)=>{
        queue.TryEnqueue(()=>window?.RestoreExisting());
    },null,Timeout.Infinite,false);
    main.Closed+=(_,_)=>{
        window=null;
        activation?.Unregister(null);
        show.Dispose();
        instance.Dispose();
    };
    main.Activate();
 }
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




