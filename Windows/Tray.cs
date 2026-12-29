using System.Runtime.InteropServices;
using Microsoft.UI.Xaml;
namespace Camero;

sealed class Tray:IDisposable {
 const uint Callback=0x8000+74;
 readonly nint hwnd, icon;
 readonly Proc proc;
 readonly Window window;
 readonly uint taskbar=RegisterWindowMessage("TaskbarCreated");
 bool added;
 [StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)]
 struct Data {
    public uint size;public nint hwnd;public uint id,flags,message;public nint icon;
    [MarshalAs(UnmanagedType.ByValTStr,SizeConst=128)]public string tip;
    public uint state,mask;
    [MarshalAs(UnmanagedType.ByValTStr,SizeConst=256)]public string info;
    public uint version;
    [MarshalAs(UnmanagedType.ByValTStr,SizeConst=64)]public string title;
    public uint infoFlags;public Guid guid;public nint balloon;
 }
 delegate nint Proc(nint h,uint msg,nuint w,nint l,nuint id,nuint data);
 [DllImport("comctl32")]static extern bool SetWindowSubclass(nint h,Proc p,nuint id,nuint data);
 [DllImport("comctl32")]static extern bool RemoveWindowSubclass(nint h,Proc p,nuint id);
 [DllImport("comctl32")]static extern nint DefSubclassProc(nint h,uint m,nuint w,nint l);
 [DllImport("user32",CharSet=CharSet.Unicode)]static extern uint RegisterWindowMessage(string s);
 [DllImport("user32",CharSet=CharSet.Unicode)]static extern nint LoadImage(nint inst,string path,uint type,int x,int y,uint flags);
 [DllImport("user32")]static extern bool ShowWindow(nint h,int cmd);
 [DllImport("user32")]static extern bool SetForegroundWindow(nint h);
 [DllImport("user32")]static extern bool DestroyIcon(nint h);
 [DllImport("shell32",CharSet=CharSet.Unicode)]static extern bool Shell_NotifyIcon(uint op,ref Data data);
 public Tray(Window w){
    window=w;hwnd=WinRT.Interop.WindowNative.GetWindowHandle(w);
    icon=LoadImage(0,Path.Combine(AppContext.BaseDirectory,"Camero.ico"),1,32,32,16);
    proc=OnMessage;if(icon!=0)SetWindowSubclass(hwnd,proc,1,0);
 }
 bool Notify(uint op){
    var d=new Data{size=(uint)Marshal.SizeOf<Data>(),hwnd=hwnd,id=1,flags=7,message=Callback,icon=icon,tip="Camero Studio · Відкрити",info="",title=""};
    return Shell_NotifyIcon(op,ref d);
 }
 internal void Restore(){
    if(added)Notify(2);added=false;ShowWindow(hwnd,9);SetForegroundWindow(hwnd);
 }
 nint OnMessage(nint h,uint m,nuint w,nint l,nuint id,nuint data){
    if(m==Callback && ((int)l is 0x202 or 0x205 or 0x400)){Restore();return 0;}
    if(m==taskbar && added && !Notify(0))Restore();
    if(m==5 && w==1 && !added && Notify(0)){
        added=true;window.DispatcherQueue.TryEnqueue(()=>{if(added)ShowWindow(hwnd,0);});
    }else if(m==5 && w!=1 && added){Notify(2);added=false;}
    return DefSubclassProc(h,m,w,l);
 }
 public void Dispose(){if(added)Notify(2);added=false;RemoveWindowSubclass(hwnd,proc,1);if(icon!=0)DestroyIcon(icon);}
}