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
                UsbAccessory[] devices=manager.getAccessoryList();
                if(devices!=null)for(UsbAccessory device:devices){
                    if(manager.hasPermission(device)){connect();break;}
                }
            }else if(UsbManager.ACTION_USB_ACCESSORY_DETACHED.equals(intent.getAction())){
                stop();
            }
        }
    };

    void connect(){
        if(activity.server==null||manager==null||pipe!=null)return;
        UsbAccessory[] accessories=manager.getAccessoryList();
        if(accessories==null)return;
        for(UsbAccessory accessory:accessories){
            if(!"Camero".equals(accessory.getManufacturer())||!"Camero Studio".equals(accessory.getModel()))continue;
            if(!manager.hasPermission(accessory)){
                if(!permissionPending){
                    permissionPending=true;
                    Intent intent=new Intent(permissionAction).setPackage(activity.getPackageName());
                    manager.requestPermission(accessory,PendingIntent.getBroadcast(activity,0,intent,
                        PendingIntent.FLAG_IMMUTABLE|PendingIntent.FLAG_UPDATE_CURRENT));
                }
                return;
            }
            ParcelFileDescriptor descriptor=manager.openAccessory(accessory);
            if(descriptor==null)return;
            Pipe started=new Pipe(descriptor);
            pipe=started;
            new Thread(()->{
                started.run();
                activity.runOnUiThread(()->{if(pipe==started)pipe=null;});
            },"Camero USB").start();
            return;
        }
    }

    void stop(){
        Pipe old=pipe;
        pipe=null;
        if(old!=null)old.close();
    }

    public void close(){
        stop();
        activity.unregisterReceiver(receiver);
    }

    private static final class Pipe implements AutoCloseable {
        private final ParcelFileDescriptor descriptor;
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
            }catch(IOException ignored){}finally{close();}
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
            }catch(IOException ignored){}finally{close();}
        }
        public void close(){
            try{socket.close();}catch(IOException ignored){}
            try{descriptor.close();}catch(IOException ignored){}
        }
    }
}
