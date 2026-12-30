package ua.camero.studio;

import android.app.PendingIntent;
import android.content.*;
import android.hardware.usb.*;
import android.os.Build;
import android.os.ParcelFileDescriptor;
import java.io.*;
import java.net.*;

final class AccessoryLink implements AutoCloseable {
    private final Main activity;
    private final UsbManager manager;
    private final String permissionAction;
    private volatile Pipe pipe;
    private boolean permissionPending;

    AccessoryLink(Main activity) {
        this.activity=activity;
        manager=activity.getSystemService(UsbManager.class);
        permissionAction=activity.getPackageName()+".USB_PERMISSION";
        IntentFilter filter=new IntentFilter(permissionAction);
        filter.addAction(UsbManager.ACTION_USB_ACCESSORY_DETACHED);
        if(Build.VERSION.SDK_INT>=33)activity.registerReceiver(receiver,filter,Context.RECEIVER_NOT_EXPORTED);
        else activity.registerReceiver(receiver,filter);
    }

    private final BroadcastReceiver receiver=new BroadcastReceiver(){
        public void onReceive(Context context,Intent intent){
            if(permissionAction.equals(intent.getAction())){
                permissionPending=false;
                denied=true;
                connect();
            }else if(UsbManager.ACTION_USB_ACCESSORY_DETACHED.equals(intent.getAction())){
                stop();
                connect();
            }
        }
    };

    private final android.os.Handler handler=new android.os.Handler(android.os.Looper.getMainLooper());
    private final Runnable probe=this::connect;
    private boolean denied,closed;
    private String previous="";
    private void status(String text){
        if(!previous.equals(text)){activity.trace(text);previous=text;}
        if(activity.server!=null&&activity.active==null)activity.addresses.setText("USB · "+text);
    }
    void connect(){
        handler.removeCallbacks(probe);
        if(activity.mode==2||closed||activity.server==null||manager==null||pipe!=null)return;
        try{
            UsbAccessory[] list=manager.getAccessoryList();
            if(list==null||list.length==0){
                if(!previous.equals("AOA не виявлено")){previous="AOA не виявлено";activity.trace(previous);}
                denied=false;return;
            }
            for(UsbAccessory a:list){
                if(!"Camero".equals(a.getManufacturer())||!"Camero Studio".equals(a.getModel()))continue;
                if(!manager.hasPermission(a)){
                    if(denied){status("немає дозволу. Зупиніть і знову підключіть");return;}
                    if(!permissionPending&&activity.hasWindowFocus()){
                        Intent intent=new Intent(permissionAction).setPackage(activity.getPackageName());
                        PendingIntent callback=PendingIntent.getBroadcast(activity,0,intent,
                            PendingIntent.FLAG_IMMUTABLE|PendingIntent.FLAG_UPDATE_CURRENT);
                        activity.trace("Запит дозволу Android");permissionPending=true;
                        manager.requestPermission(a,callback);
                    }
                    status("підтвердьте доступ до аксесуара");
                    return;
                }
                permissionPending=false;denied=false;
                ParcelFileDescriptor fd=manager.openAccessory(a);
                if(fd==null){status("аксесуар зайнятий, повторюємо");return;}
                Pipe started=new Pipe(fd);
                pipe=started;
                status("аксесуар відкрито, очікування ПК");
                new Thread(()->{
                    started.run();
                    handler.post(()->{
                        if(pipe!=started)return;
                        pipe=null;
                        status("відновлення зв’язку · "+started.result);
                        handler.postDelayed(probe,900);
                    });
                },"Camero USB").start();
                return;
            }
            status("інший аксесуар. Перепідключіть кабель");
        }catch(RuntimeException e){
            permissionPending=false;
            status("помилка доступу: "+e.getClass().getSimpleName());
        }finally{
            if(!closed&&activity.server!=null&&pipe==null)handler.postDelayed(probe,1000);
        }
    }

    void stop(){
        handler.removeCallbacks(probe);
        denied=false;permissionPending=false;
        Pipe old=pipe;
        pipe=null;
        if(old!=null)old.close();
    }

    public void close(){
        stop();
        closed=true;activity.unregisterReceiver(receiver);
    }

    private static final class Pipe implements AutoCloseable {
        private final ParcelFileDescriptor descriptor;
        volatile String result="канал закрито";
        private final Socket socket=new Socket();
        Pipe(ParcelFileDescriptor descriptor){this.descriptor=descriptor;}
        void run(){
            try{
                socket.connect(new InetSocketAddress("127.0.0.1",18766),2000);
                socket.setTcpNoDelay(true);
                FileInputStream in=new FileInputStream(descriptor.getFileDescriptor());
                FileOutputStream out=new FileOutputStream(descriptor.getFileDescriptor());
                new Thread(()->copyAndClose(in,output()),"Camero USB input").start();
                copyAndClose(socket.getInputStream(),out);
            }catch(IOException ex){result=ex.getClass().getSimpleName();}finally{close();}
        }
        private OutputStream output(){
            try{return socket.getOutputStream();}
            catch(IOException e){return null;}
        }
        private void copyAndClose(InputStream in,OutputStream out){
            try{
                if(out==null)return;
                byte[] buffer=new byte[16384];
                for(int count;(count=in.read(buffer))>=0;){
                    if(count>0)out.write(buffer,0,count);
                }
            }catch(IOException ex){result=ex.getClass().getSimpleName();}finally{close();}
        }
        public void close(){
            try{socket.close();}catch(IOException ignored){}
            try{descriptor.close();}catch(IOException ignored){}
        }
    }
}

