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
 TextView stats,usbLog;
 final ArrayDeque<String> history=new ArrayDeque<>();
 void trace(String line){
    if(isDestroyed())return;
    String time=new java.text.SimpleDateFormat("HH:mm:ss",Locale.ROOT).format(new Date());
    if(history.size()>=16)history.removeFirst();
    history.addLast(time+"  "+line);usbLog.setText(String.join("\n",history));
 }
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
 static final int orange=0xffff5714;
 ImageView mark;
 JSONObject params;
 volatile Wire active;
 volatile DatagramSocket discovery;
 android.net.wifi.WifiManager.MulticastLock multicast;
 final Map<Button,String[]> keys=new LinkedHashMap<>();
 final Set<String> overrides=new HashSet<>();
 LinearLayout column(int color){
    LinearLayout l=new LinearLayout(this);l.setOrientation(LinearLayout.VERTICAL);
    GradientDrawable bg=new GradientDrawable();bg.setCornerRadius(dp(22));bg.setColor(color);l.setBackground(bg);
    if(color!=0xff171717)l.setPadding(dp(13),dp(12),dp(13),dp(12));return l;
 }
 void group(LinearLayout parent,String title,String key,String[] names,String[] values){
    TextView heading=label(title,14);heading.setGravity(Gravity.START);parent.addView(heading);
    LinearLayout row=new LinearLayout(this);parent.addView(row);
    for(int i=0;i<names.length;i++){
        Button b=button(names[i],orange);b.setTextSize(13);b.setPadding(0,0,0,0);String value=values[i];
        LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(0,dp(42),1);lp.setMargins(dp(2),0,dp(2),dp(10));row.addView(b,lp);
        keys.put(b,new String[]{key,value});b.setOnClickListener(v->edit(key,key.equals("lens")?(Object)value:Integer.valueOf(value)));
    }
 }
 int availableLenses;
 void scanLenses(){
    new Thread(()->{
        try{
            int detected=Modes.discover(getSystemService(android.hardware.camera2.CameraManager.class));
            runOnUiThread(()->{
                if(isDestroyed()||active!=null||detected==0)return;
                availableLenses=detected;
                try{params.put("lens",Modes.choose(detected,params.optString("lens")));}catch(JSONException ignored){}
                refresh();
            });
        }catch(Exception ignored){}
    },"Camero lenses").start();
 }
 void refresh(){
    for(Map.Entry<Button,String[]> entry:keys.entrySet()){
        String[] pair=entry.getValue();
        if("lens".equals(pair[0]))entry.getKey().setVisibility(Modes.has(availableLenses,pair[1])?View.VISIBLE:View.GONE);
        entry.getKey().getBackground().setTint(params.optString(pair[0]).equals(pair[1])?orange:0xffc5c5c5);
    }
    mic.setText(audio?"Мікрофон · увімкнено":"Мікрофон · вимкнено");mic.getBackground().setTint(audio?orange:0xffc5c5c5);
 }
 void edit(String key,Object value){
    try{params.put(key,value);if(active==null)overrides.add(key);else publish();refresh();}catch(Exception ignored){}
 }
 final ExecutorService writer=Executors.newSingleThreadExecutor();
 void publish(){
    Wire w=active;if(w==null)return;
    byte[] p=Wire.join(new byte[]{7},params.toString().getBytes(UTF_8));
    writer.execute(()->{if(active==w)try{w.send(p);}catch(Exception e){try{w.socket.close();}catch(Exception ignored){}}});
 }
 void receive(Stream stream,JSONObject j){
    if(stream.closed||client!=stream.wire.socket)return;
    boolean first=active!=stream.wire;
    active=stream.wire;
    try{
        for(String key:overrides)j.put(key,params.get(key));
        boolean send=!overrides.isEmpty();overrides.clear();
        availableLenses=stream.modes.lensMask();
        String selected=Modes.choose(availableLenses,j.optString("lens","back"));
        if(!selected.equals(j.optString("lens"))){j.put("lens",selected);send=true;}
        audio=j.optBoolean("mic",true)&&checkSelfPermission(RECORD_AUDIO)==0;
        if(audio!=j.optBoolean("mic",true)){j.put("mic",audio);send=true;}
        params=new JSONObject(j.toString());refresh();
        if(send)publish();
        if(first)mark.setVisibility(View.GONE);
        stream.update(j);
    }catch(Exception e){stream.disconnect();}
 }
 void discover(ServerSocket owner){
    try(DatagramSocket udp=new DatagramSocket(18767)){
        if(server!=owner)return;
        discovery=udp;udp.setSoTimeout(1500);
        byte[] bytes=new byte[128];
        while(server==owner){
            DatagramPacket p=new DatagramPacket(bytes,bytes.length);
            try{udp.receive(p);}catch(SocketTimeoutException wait){continue;}
            String q=new String(bytes,0,p.getLength(),UTF_8);
            if(!p.getAddress().isSiteLocalAddress()||!q.matches("Camero-Discover/1 [0-9a-f]{32}"))continue;
            byte[] reply=q.replace("Discover","Phone").getBytes(UTF_8);
            udp.send(new DatagramPacket(reply,reply.length,p.getAddress(),p.getPort()));
        }
    }catch(Exception ignored){}
 }
 @Override public void onCreate(Bundle bundle){
    super.onCreate(bundle);
    LinearLayout root=column(0xff171717);
    root.setOnApplyWindowInsetsListener((v,ins)->{int p=dp(14);v.setPadding(p+ins.getSystemWindowInsetLeft(),p+ins.getSystemWindowInsetTop(),p+ins.getSystemWindowInsetRight(),p+ins.getSystemWindowInsetBottom());return ins;});
    TextView title=label("◌   C A M E R O",19);title.setGravity(Gravity.START);root.addView(title);
    ScrollView scroll=new ScrollView(this);scroll.setVerticalScrollBarEnabled(false);
    LinearLayout stack=column(0xff171717);scroll.addView(stack);root.addView(scroll,new LinearLayout.LayoutParams(-1,0,1));
    LinearLayout connect=column(0xff101010);stack.addView(connect);
    state=label("Готово до підключення",16);connect.addView(state);
    FrameLayout frame=new FrameLayout(this);
    preview=new TextureView(this);preview.setAlpha(0);frame.addView(preview);
    mark=new ImageView(this);mark.setImageResource(getApplicationInfo().icon);
    frame.addView(mark,new FrameLayout.LayoutParams(dp(92),dp(92),Gravity.CENTER));
    connect.addView(frame,new LinearLayout.LayoutParams(-1,dp(166)));
    addresses=label("На ПК виберіть USB, Wi-Fi або Авто",14);addresses.setTextIsSelectable(true);connect.addView(addresses);
    start=button("Підключити",orange);connect.addView(start,new LinearLayout.LayoutParams(-1,dp(48)));
    stack.addView(label("К А М Е Р А",12));
    LinearLayout config=column(0xff252525);stack.addView(config);
    group(config,"Роздільність","height",new String[]{"720p","1080p","4K"},new String[]{"720","1080","2160"});
    group(config,"Кадри за секунду","fps",new String[]{"30","60"},new String[]{"30","60"});
    group(config,"Об’єктив","lens",new String[]{"Основна","Надширока","Передня"},new String[]{"back","wide","front"});
    mic=button("Мікрофон · увімкнено",orange);config.addView(mic,new LinearLayout.LayoutParams(-1,dp(48)));
    stack.addView(label("USB: виберіть USB на ПК й дозвольте доступ до аксесуара. Wi-Fi: підключіть обидва пристрої до однієї мережі. Якщо код не з’являється, введіть IP телефона в Camero Studio → Підключення.",13));
    stats=label("",13);connect.addView(stats);
    usbLog=label("USB · ще немає подій",13);usbLog.setTextIsSelectable(true);
    Button usbDetails=button("Діагностика USB",0xffc5c5c5);
    stack.addView(usbDetails);stack.addView(usbLog);usbLog.setVisibility(View.GONE);
    usbDetails.setOnClickListener(v->usbLog.setVisibility(usbLog.getVisibility()==View.GONE?View.VISIBLE:View.GONE));
    new Updates(this,stack,root);
    setContentView(root);
    try{params=new JSONObject("{\"height\":1080,\"fps\":30,\"lens\":\"back\",\"mic\":true}");}catch(Exception ignored){}
    refresh();
    start.setOnClickListener(v->{if(server!=null)stop();else if(checkSelfPermission(CAMERA)!=0||audio&&checkSelfPermission(RECORD_AUDIO)!=0)requestPermissions(new String[]{CAMERA,RECORD_AUDIO},1);else listen();});
    mic.setOnClickListener(v->{if(!audio&&checkSelfPermission(RECORD_AUDIO)!=0){requestPermissions(new String[]{RECORD_AUDIO},2);return;}audio=!audio;edit("mic",audio);});
 }
 @Override public void onRequestPermissionsResult(int code,String[] names,int[] grants){
    super.onRequestPermissionsResult(code,names,grants);
    if(code==2){audio=checkSelfPermission(RECORD_AUDIO)==0;edit("mic",audio);return;}
    if(checkSelfPermission(CAMERA)!=PackageManager.PERMISSION_GRANTED){state.setText("Дозвольте доступ до камери");return;}
    if(checkSelfPermission(RECORD_AUDIO)!=0){audio=false;edit("mic",false);}
    if(visible)listen();else pendingStart=true;
 }
 AccessoryLink accessory;
 boolean pendingStart;
 @Override protected void onNewIntent(android.content.Intent intent){
    super.onNewIntent(intent);setIntent(intent);
    if(accessory!=null)accessory.connect();
 }
 @Override protected void onDestroy(){
    if(accessory!=null)accessory.close();
    writer.shutdownNow();
    super.onDestroy();
 }
 @Override protected void onResume(){super.onResume();if(server==null)scanLenses();if(pendingStart){pendingStart=false;listen();}else if(accessory!=null)accessory.connect();}
 @Override protected void onStart(){super.onStart();visible=true;}
 @Override protected void onStop(){visible=false;stop();super.onStop();}
 void stop(){
    stats.setText("");if(accessory!=null)accessory.stop();
    ServerSocket old=server;server=null;active=null;mark.setVisibility(View.VISIBLE);
    if(discovery!=null)discovery.close();
    if(multicast!=null&&multicast.isHeld())multicast.release();
    try{if(old!=null)old.close();}catch(Exception ignored){}
    try{if(client!=null)client.close();}catch(Exception ignored){}
    if(dialog!=null)dialog.cancel();
    if(ad!=null)try{nsd.unregisterService(ad);}catch(Exception ignored){}
    ad=null;preview.setAlpha(0);start.setText("Підключити");state.setText("Готово до підключення");
    addresses.setText("На ПК виберіть USB, Wi-Fi або Авто");getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
 }
 void listen(){
    if(server!=null)return;
    try{
        ServerSocket s=new ServerSocket();s.setReuseAddress(true);s.bind(new InetSocketAddress(18766));server=s;
        start.setText("Зупинити");getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        try{
            multicast=getSystemService(android.net.wifi.WifiManager.class).createMulticastLock("Camero");
            multicast.acquire();
        }catch(Exception ignored){}
        new Thread(()->discover(s),"Camero discovery").start();
        new Thread(()->accept(s),"Camero LAN").start();
        if(accessory==null)accessory=new AccessoryLink(this);
        accessory.connect();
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
        runOnUiThread(()->{if(server==s&&!addresses.getText().toString().startsWith("USB ·"))addresses.setText("Wi-Fi   ·   "+String.join("   /   ",ips));});
    }catch(Exception ignored){}
    byte[] trusted=null;
    String last="Очікування ПК · звірте код на обох пристроях";
    while(server==s){
        String status=last;runOnUiThread(()->{if(server==s){state.setText(status);preview.setAlpha(0);}});
        try(Socket c=s.accept()){
            if(server!=s)return;
            client=c;if(!c.getInetAddress().isSiteLocalAddress()&&!c.getInetAddress().isLoopbackAddress())continue;
            boolean usb=c.getInetAddress().isLoopbackAddress();
            if(usb)runOnUiThread(()->trace("USB · локальний канал відкрито"));
            Wire wire=new Wire(c);String code=wire.pair();
            if(usb)runOnUiThread(()->trace("USB · обмін ключами завершено"));
            if(!Arrays.equals(trusted,wire.peer)){
            CountDownLatch latch=new CountDownLatch(1);AtomicBoolean ok=new AtomicBoolean();
            runOnUiThread(()->{
                if(server!=s||client!=c||!visible||isFinishing()){latch.countDown();return;}
                dialog=new AlertDialog.Builder(this).setTitle("Код ПК: "+code).setMessage("Підтвердьте лише якщо код у Camero Studio збігається.")
                 .setPositiveButton("Коди однакові",(d,n)->{ok.set(true);latch.countDown();}).setNegativeButton("Відхилити",(d,n)->latch.countDown()).setOnCancelListener(d->latch.countDown()).show();
            });
            if(!latch.await(38,TimeUnit.SECONDS)||!ok.get()||server!=s)continue;
            }
            wire.confirm();if(usb)runOnUiThread(()->trace("USB · ПК підтверджено"));
            if(server!=s)return;
            trusted=wire.peer.clone();
            runOnUiThread(()->{if(client==c&&server==s){preview.setAlpha(1);state.setText("Підключено · запуск камери");}});
            try(Stream stream=new Stream(this,wire)){
                while(server==s){
                    byte[] msg=wire.read();
                    if(msg[0]==5)wire.send(msg);
                    if(msg[0]==9)stream.recover();
                    if(msg[0]==4){JSONObject j=new JSONObject(new String(msg,1,msg.length-1,UTF_8));runOnUiThread(()->receive(stream,j));}
                }
            }
        }catch(Exception ex){last=(trusted==null?"Очікування ПК":"Відновлення зв’язку")+" · "+ex.getClass().getSimpleName();}
        finally{if(server==s){client=null;active=null;runOnUiThread(()->{mark.setVisibility(View.VISIBLE);if(dialog!=null)dialog.dismiss();});}}
    }
 }
}