package ua.camero.studio;

import android.content.*;
import android.content.pm.*;
import android.net.Uri;
import android.provider.Settings;
import android.widget.*;
import java.io.*;
import java.net.*;
import java.security.MessageDigest;
import java.util.*;
import java.util.regex.*;
import org.json.*;

final class Updates {
 final Main app;final TextView status;final Button action;final SharedPreferences prefs;
 static final String repo="CrayyTrayy/Camero";
 static final String name="Camero.apk";
 JSONObject asset;String tag,notes;long build;
 boolean busy;
 final android.app.Dialog popup;
 final LinearLayout banner;
 void showPopup(){
    if(app.isFinishing()||app.isDestroyed()||popup.isShowing())return;
    popup.show();
    banner.setAlpha(0);banner.animate().alpha(1).setDuration(180).start();
 }
 final TextView notice;
 final Button installButton;
 void message(String text){status.setText(text);notice.setText(text);}
 String label(){return tag+(build>0?" · збірка "+build:"");}
 Updates(Main activity,LinearLayout stack,LinearLayout root){
    app=activity;prefs=app.getSharedPreferences("updates",0);
    status=app.label("Оновлення Camero",14);stack.addView(status);
    action=app.button("Перевірити оновлення",Main.orange);app.ui.add(stack,action,6);
    banner=app.column(0xff252525);
    popup=new android.app.Dialog(app);
    popup.requestWindowFeature(android.view.Window.FEATURE_NO_TITLE);
    android.view.Window w=popup.getWindow();
    w.setBackgroundDrawableResource(android.R.color.transparent);w.setDimAmount(.54f);
    ScrollView wrap=new ScrollView(app);
    int space=app.dp(16);wrap.setPadding(space,space,space,space);
    wrap.addView(banner);popup.setContentView(wrap);
    android.graphics.drawable.GradientDrawable surface=app.ui.bg(0xff303033,26);
    surface.setStroke(app.dp(1),0xff111111);banner.setBackground(surface);
    app.ui.pad(banner,19,19);
    TextView heading=app.label("Доступне оновлення",20);
    heading.setTypeface(android.graphics.Typeface.DEFAULT_BOLD);banner.addView(heading);
    popup.setOnShowListener(d->{
        w.setLayout(-1,-2);
        if(android.os.Build.VERSION.SDK_INT>=31)app.ui.stage.setRenderEffect(android.graphics.RenderEffect.createBlurEffect(space,space,android.graphics.Shader.TileMode.CLAMP));
    });
    popup.setOnDismissListener(d->{if(android.os.Build.VERSION.SDK_INT>=31)app.ui.stage.setRenderEffect(null);});
    wrap.addOnLayoutChangeListener((v,l,t,r,b,ol,ot,or,ob)->{
        int p=Math.max(space,(r-l-app.dp(390))/2);if(p!=v.getPaddingLeft())v.setPadding(p,space,p,space);
    });
    notice=app.label("",15);
    notice.setAccessibilityLiveRegion(android.view.View.ACCESSIBILITY_LIVE_REGION_POLITE);
    banner.addView(notice);
    LinearLayout buttons=new LinearLayout(app);
    app.ui.add(banner,buttons,12);
    installButton=app.button("Оновити",Main.orange);
    Button later=app.button("Пізніше",0xffc5c5c5);
    buttons.addView(installButton,new LinearLayout.LayoutParams(0,-2,1));
    LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(0,-2,1);
    lp.leftMargin=app.dp(8);buttons.addView(later,lp);
    later.setOnClickListener(v->popup.dismiss());
    installButton.setOnClickListener(v->action.performClick());
    Button auto=app.button("",0xffc5c5c5);app.ui.add(stack,auto,12);
    showAuto(auto);
    auto.setOnClickListener(v->{prefs.edit().putBoolean("auto",!prefs.getBoolean("auto",true)).apply();showAuto(auto);});
    action.setOnClickListener(v->{
        if(busy)return;
        if(asset==null){run(false);return;}
        if(app.server!=null){message("Зупиніть передачу перед оновленням");return;}
        if(!popup.isShowing()){message("Camero "+label());showPopup();return;}
            try{
                if(!app.getPackageManager().canRequestPackageInstalls()){
                    message("Дозвольте встановлення з Camero й повторіть");
                    app.startActivity(new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,Uri.parse("package:"+app.getPackageName())));
                }else run(true);
            }catch(Exception e){message("Перевірте дозвіл на встановлення програм");}

    });
    if(prefs.getBoolean("auto",true))run(false);
 }
 void showAuto(Button b){b.setText("Автоперевірка · "+(prefs.getBoolean("auto",true)?"так":"ні"));}
 void ui(Runnable work){app.runOnUiThread(()->{if(!app.isDestroyed()&&!app.isFinishing())work.run();});}
 void run(boolean install){
    busy=true;action.setEnabled(false);installButton.setEnabled(false);message(install?"Завантаження…":"Перевірка GitHub…");
    new Thread(()->{
        try{if(install)download();else check();}
        catch(Exception e){ui(()->{asset=null;message(e instanceof SecurityException?"Перевірка APK не пройдена":"Оновлення недоступні · перевірте інтернет і доступ до GitHub");});}
        finally{ui(()->{busy=false;action.setEnabled(true);installButton.setEnabled(true);installButton.setText(asset==null?"Повторити":"Оновити");action.setText(asset==null?"Перевірити оновлення":"Оновити до "+label());});}
    },"Camero updates").start();
 }
 void fetch(String url,OutputStream out,long size)throws Exception{
    HttpURLConnection c=(HttpURLConnection)new URL(url).openConnection();
    c.setUseCaches(false);c.setRequestProperty("User-Agent","Camero-Android");c.setConnectTimeout(12000);c.setReadTimeout(25000);
    try{
        if(c.getResponseCode()!=200||!"https".equals(c.getURL().getProtocol()))throw new IOException();
        try(InputStream in=c.getInputStream()){
            byte[] b=new byte[32768];long total=0;int percent=-1;
            for(int n;(n=in.read(b))!=-1;){
                total+=n;if(total>(size>0?size:1048576))throw new IOException();
                out.write(b,0,n);
                if(size>0&&total*100/size!=percent){
                    percent=(int)(total*100/size);String text="Завантажено "+percent+" %";ui(()->message(text));
                }
            }
            if(size>0&&total!=size)throw new IOException();
        }
    }finally{c.disconnect();}
 }
 PackageInfo self()throws Exception{return app.getPackageManager().getPackageInfo(app.getPackageName(),PackageManager.GET_SIGNING_CERTIFICATES);}
 void check()throws Exception{
    ByteArrayOutputStream data=new ByteArrayOutputStream();
    fetch("https://api.github.com/repos/"+repo+"/releases/latest",data,0);
    JSONObject r=new JSONObject(data.toString("UTF-8"));tag=r.getString("tag_name");notes=r.optString("body","");
    if(!tag.matches("v[0-9]+\\.[0-9]+\\.[0-9]+")||r.getBoolean("draft")||r.getBoolean("prerelease"))throw new IOException();
    PackageInfo current=self();
    Matcher m=Pattern.compile("android-build:([0-9]+)").matcher(notes);
    build=m.find()?Long.parseLong(m.group(1)):0;
    notes=notes.replaceAll("<!-- (android|windows)-build:[0-9]+ -->","").trim();
    String[] next=tag.substring(1).split("\\."),now=current.versionName.split("\\.");
    int cmp=0;for(int i=0;i<3&&cmp==0;i++)cmp=Integer.compare(Integer.parseInt(next[i]),Integer.parseInt(now[i]));
    if(cmp<0||cmp==0&&build<=current.getLongVersionCode()){
        ui(()->message("Встановлено актуальну версію "+current.versionName));return;
    }
    JSONArray list=r.getJSONArray("assets");
    for(int i=0;i<list.length();i++){
        JSONObject a=list.getJSONObject(i);
        if(name.equals(a.getString("name"))&&"uploaded".equals(a.getString("state"))){
            a.getString("digest");ui(()->{asset=a;message("Camero "+label());showPopup();});return;
        }
    }
    throw new IOException();
 }
 void download()throws Exception{
    long size=asset.getLong("size");if(size<1||size>150000000)throw new SecurityException();
    File tmp=File.createTempFile("update",".apk",app.getCacheDir());
    try{
        MessageDigest md=MessageDigest.getInstance("SHA-256");
        try(OutputStream out=new java.security.DigestOutputStream(new FileOutputStream(tmp),md)){
            fetch("https://github.com/"+repo+"/releases/download/"+tag+"/"+name,out,size);
        }
        StringBuilder hash=new StringBuilder("sha256:");
        for(byte b:md.digest())hash.append(String.format(Locale.ROOT,"%02x",b&255));
        if(!hash.toString().equals(asset.getString("digest")))throw new SecurityException();
        PackageInfo pkg=app.getPackageManager().getPackageArchiveInfo(tmp.getPath(),PackageManager.GET_SIGNING_CERTIFICATES),current=self();
        if(pkg==null||!current.packageName.equals(pkg.packageName)||!tag.equals("v"+pkg.versionName)||
           pkg.getLongVersionCode()<=current.getLongVersionCode()||(build>0&&pkg.getLongVersionCode()!=build)||
           pkg.signingInfo==null||!Arrays.equals(current.signingInfo.getApkContentsSigners(),pkg.signingInfo.getApkContentsSigners()))throw new SecurityException();
        if(!tmp.renameTo(UpdateFile.file(app)))throw new IOException();
        ui(()->{
            try{
                if(!app.visible||app.server!=null){message("Повторіть оновлення після зупинки передачі");return;}
                app.startActivity(new Intent(Intent.ACTION_VIEW).setDataAndType(UpdateFile.URI,UpdateFile.MIME).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION));
                message("Підтвердьте встановлення в Android");
            }catch(Exception e){message("Не вдалося запустити інсталятор");}
        });
    }finally{tmp.delete();}
 }
}
