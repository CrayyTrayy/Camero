package ua.camero.studio;
import android.app.*;
import android.content.*;
import android.content.pm.PackageManager;
import android.os.*;
import android.view.*;
import android.widget.*;
import android.graphics.*;
import android.graphics.drawable.GradientDrawable;
import android.net.nsd.*;
import java.net.*;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.*;
import org.json.*;
import static android.Manifest.permission.*;
import static java.nio.charset.StandardCharsets.UTF_8;

public class Main extends Activity {
 TextView state,addresses; Button start,mic;TextureView preview;
 volatile ServerSocket server;volatile Socket client;volatile boolean audio=true;
 NsdManager nsd;NsdManager.RegistrationListener ad;
 AlertDialog dialog;boolean visible;
 int dp(int v){return Math.round(v*getResources().getDisplayMetrics().density);}
 TextView label(String title,int size){
    TextView t=new TextView(this);t.setText(title);t.setTextColor(0xffeeeeee);t.setTextSize(size);t.setGravity(Gravity.CENTER);t.setPadding(0,dp(7),0,dp(7));return t;
 }
 Button button(String text,int color){
    Button b=new Button(this);b.setAllCaps(false);b.setText(text);b.setTextColor(Color.BLACK);
    GradientDrawable bg=new GradientDrawable();bg.setColor(color);bg.setCornerRadius(dp(30));b.setBackground(bg);return b;
 }
 @Override public void onCreate(Bundle bundle){
    super.onCreate(bundle);
    LinearLayout root=new LinearLayout(this);root.setOrientation(LinearLayout.VERTICAL);root.setBackgroundColor(0xff171717);
    root.setOnApplyWindowInsetsListener((v,ins)->{int p=dp(14);v.setPadding(p+ins.getSystemWindowInsetLeft(),p+ins.getSystemWindowInsetTop(),p+ins.getSystemWindowInsetRight(),p+ins.getSystemWindowInsetBottom());return ins;});
    root.addView(label("●   C A M E R O     /     Android",17));
    preview=new TextureView(this);root.addView(preview,new LinearLayout.LayoutParams(-1,0,1));
    state=label("USB-модем або локальна мережа Wi-Fi",14);root.addView(state);
    addresses=label("На ПК виберіть Wi-Fi",13);root.addView(addresses);
    LinearLayout row=new LinearLayout(this);start=button("Підключити",0xffff5714);mic=button("Мікрофон ✓",0xffc5c5c5);
    row.addView(start,new LinearLayout.LayoutParams(0,dp(48),1));LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(0,dp(48),1);lp.leftMargin=dp(10);row.addView(mic,lp);root.addView(row);setContentView(root);
    start.setOnClickListener(v->{if(server!=null)stop();else if(checkSelfPermission(CAMERA)!=0||audio&&checkSelfPermission(RECORD_AUDIO)!=0)requestPermissions(new String[]{CAMERA,RECORD_AUDIO},1);else listen();});
    mic.setOnClickListener(v->{audio=!audio;mic.setText(audio?"Мікрофон ✓":"Без звуку");});
 }
 @Override public void onRequestPermissionsResult(int code,String[] names,int[] grants){
    super.onRequestPermissionsResult(code,names,grants);
    if(checkSelfPermission(CAMERA)!=PackageManager.PERMISSION_GRANTED){state.setText("Дозвольте доступ до камери");return;}
    if(checkSelfPermission(RECORD_AUDIO)!=0){audio=false;mic.setText("Без звуку");}
    if(visible)listen();
 }
 @Override protected void onStart(){super.onStart();visible=true;}
 @Override protected void onStop(){visible=false;stop();super.onStop();}
 void stop(){
    ServerSocket old=server;server=null;
    try{if(old!=null)old.close();}catch(Exception ignored){}
    try{if(client!=null)client.close();}catch(Exception ignored){}
    if(dialog!=null)dialog.cancel();
    if(ad!=null)try{nsd.unregisterService(ad);}catch(Exception ignored){}
    ad=null;preview.setAlpha(0);start.setText("Підключити");state.setText("Зупинено");
    addresses.setText("На ПК виберіть Wi-Fi");getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
 }
 void listen(){
    if(server!=null)return;
    try{
        ServerSocket s=new ServerSocket();s.setReuseAddress(true);s.bind(new InetSocketAddress(18766));server=s;
        start.setText("Зупинити");getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        new Thread(()->accept(s),"Camero LAN").start();
        nsd=(NsdManager)getSystemService(NSD_SERVICE);NsdServiceInfo info=new NsdServiceInfo();
        info.setServiceName("Camero Android");info.setServiceType("_camero4._tcp.");info.setPort(18766);
        ad=new NsdManager.RegistrationListener(){
            public void onServiceRegistered(NsdServiceInfo i){} public void onRegistrationFailed(NsdServiceInfo i,int e){}
            public void onServiceUnregistered(NsdServiceInfo i){} public void onUnregistrationFailed(NsdServiceInfo i,int e){}
        };nsd.registerService(info,NsdManager.PROTOCOL_DNS_SD,ad);
    }catch(Exception e){state.setText("Помилка мережі: "+e.getMessage());}
 }
 void accept(ServerSocket s){
    try{
        List<String> ips=new ArrayList<>();
        for(NetworkInterface net:Collections.list(NetworkInterface.getNetworkInterfaces()))
            for(InetAddress a:Collections.list(net.getInetAddresses()))if(a instanceof Inet4Address&&a.isSiteLocalAddress())ips.add(a.getHostAddress());
        runOnUiThread(()->{if(server==s)addresses.setText("Wi-Fi   ·   "+String.join("   /   ",ips));});
    }catch(Exception ignored){}
    String last="Очікування ПК";
    while(server==s){
        String status=last;runOnUiThread(()->{if(server==s){state.setText(status);preview.setAlpha(0);}});
        try(Socket c=s.accept()){
            if(server!=s)return;
            client=c;if(!c.getInetAddress().isSiteLocalAddress()&&!c.getInetAddress().isLoopbackAddress())continue;
            Wire wire=new Wire(c);String code=wire.pair();
            CountDownLatch latch=new CountDownLatch(1);AtomicBoolean ok=new AtomicBoolean();
            runOnUiThread(()->{
                if(server!=s||client!=c||!visible){latch.countDown();return;}
                dialog=new AlertDialog.Builder(this).setTitle("Код ПК: "+code).setMessage("Підтвердьте лише якщо код у Camero Studio збігається.")
                 .setPositiveButton("Коди однакові",(d,n)->{ok.set(true);latch.countDown();}).setNegativeButton("Відхилити",(d,n)->latch.countDown()).setOnCancelListener(d->latch.countDown()).show();
            });
            if(!latch.await(38,TimeUnit.SECONDS)||!ok.get()||server!=s)continue;
            wire.confirm();
            runOnUiThread(()->{if(client==c){preview.setAlpha(1);state.setText("Підключено · запуск камери");}});
            try(Stream stream=new Stream(this,wire)){
                while(server==s){
                    byte[] msg=wire.read();
                    if(msg[0]==5)wire.send(msg);
                    if(msg[0]==4)stream.update(new JSONObject(new String(msg,1,msg.length-1,UTF_8)));
                }
            }
        }catch(Exception ex){last="Очікування ПК · "+ex.getClass().getSimpleName();}
        finally{if(server==s){client=null;runOnUiThread(()->{if(dialog!=null)dialog.dismiss();});}}
    }
 }
}