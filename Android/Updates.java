package ua.camero.studio;
import android.app.AlertDialog;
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
 Updates(Main activity,LinearLayout stack){
    app=activity;prefs=app.getSharedPreferences("updates",0);
    status=app.label("Оновлення Camero",14);stack.addView(status);
    action=app.button("Перевірити оновлення",Main.orange);stack.addView(action);
    Button auto=app.button("",0xffc5c5c5);stack.addView(auto);
    showAuto(auto);
    auto.setOnClickListener(v->{prefs.edit().putBoolean("auto",!prefs.getBoolean("auto",true)).apply();showAuto(auto);});
    action.setOnClickListener(v->{
        if(busy)return;
        if(asset==null){run(false);return;}
        if(app.server!=null){status.setText("Зупиніть передачу перед оновленням");return;}
        new AlertDialog.Builder(app).setTitle("Camero "+tag).setMessage(notes)
         .setNegativeButton("Пізніше",null).setPositiveButton("Оновити зараз",(d,n)->{
            try{
                if(!app.getPackageManager().canRequestPackageInstalls()){
                    status.setText("Дозвольте встановлення з Camero й повторіть");
                    app.startActivity(new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,Uri.parse("package:"+app.getPackageName())));
                }else run(true);
            }catch(Exception e){status.setText("Перевірте дозвіл на встановлення програм");}
         }).show();
    });
    if(prefs.getBoolean("auto",true))run(false);
 }
 void showAuto(Button b){b.setText("Автоперевірка · "+(prefs.getBoolean("auto",true)?"так":"ні"));}
 void ui(Runnable work){app.runOnUiThread(()->{if(!app.isDestroyed()&&!app.isFinishing())work.run();});}
 void run(boolean install){
    busy=true;action.setEnabled(false);status.setText(install?"Завантаження…":"Перевірка GitHub…");
    new Thread(()->{
        try{if(install)download();else check();}
        catch(Exception e){ui(()->{asset=null;status.setText(e instanceof SecurityException?"Перевірка APK не пройдена":"Оновлення недоступні · перевірте інтернет і доступ до GitHub");});}
        finally{ui(()->{busy=false;action.setEnabled(true);action.setText(asset==null?"Перевірити оновлення":"Оновити до "+tag);});}
    },"Camero updates").start();
 }
 void fetch(String url,OutputStream out,long size)throws Exception{
    HttpURLConnection c=(HttpURLConnection)new URL(url).openConnection();
    c.setRequestProperty("User-Agent","Camero-Android");c.setConnectTimeout(12000);c.setReadTimeout(25000);
    try{
        if(c.getResponseCode()!=200||!"https".equals(c.getURL().getProtocol()))throw new IOException();
        try(InputStream in=c.getInputStream()){
            byte[] b=new byte[32768];long total=0;int percent=-1;
            for(int n;(n=in.read(b))!=-1;){
                total+=n;if(total>(size>0?size:1048576))throw new IOException();
                out.write(b,0,n);
                if(size>0&&total*100/size!=percent){
                    percent=(int)(total*100/size);String text="Завантажено "+percent+" %";ui(()->status.setText(text));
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
        ui(()->status.setText("Встановлено актуальну версію "+current.versionName));return;
    }
    JSONArray list=r.getJSONArray("assets");
    for(int i=0;i<list.length();i++){
        JSONObject a=list.getJSONObject(i);
        if(name.equals(a.getString("name"))&&"uploaded".equals(a.getString("state"))){
            a.getString("digest");ui(()->{asset=a;status.setText("Доступна нова збірка "+tag);android.widget.Toast.makeText(app,"Доступна Camero "+tag,Toast.LENGTH_LONG).show();});return;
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
                if(!app.visible||app.server!=null){status.setText("Повторіть оновлення після зупинки передачі");return;}
                app.startActivity(new Intent(Intent.ACTION_VIEW).setDataAndType(UpdateFile.URI,UpdateFile.MIME).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION));
                status.setText("Підтвердьте встановлення в Android");
            }catch(Exception e){status.setText("Не вдалося запустити інсталятор");}
        });
    }finally{tmp.delete();}
 }
}
