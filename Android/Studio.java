package ua.camero.studio;
import android.app.*;
import android.content.*;
import android.graphics.*;
import android.graphics.drawable.*;
import android.view.*;
import android.widget.*;
import org.json.*;
import java.util.*;
import static android.view.Gravity.*;
import static ua.camero.studio.Main.orange;

final class Studio {
 final Main a;
 final SharedPreferences prefs;
 FrameLayout stage,sheet;
 LinearLayout overlay,home,quick,body,panel,modes,tabs;
 ScrollView scroll;
 TextView message,title,headline,done,value,hint,profile,hide,link;
 Button info,settings,network,auto,save,apply;
 int page,index,slot=1;
 boolean live,hidden;
 SeekBar scale;
 final String[] channels={"Авто","USB","Wi-Fi"};
 static final String[] keys={"bitrate","zoom","focus","bias","iso","shutter","kelvin"};
 final String[] labels={"Бітрейт","Зум","Фокус","Експозиція","ISO","Витримка","Температура"};
 static final double[] initial={16,1,.5,0,200,120,5000};
 final double[] min={2,1,0,-3,25,30,2000},max={90,8,1,3,3200,4000,9000},step={1,.1,.01,.1,1,1,50};
 static JSONObject defaults(){
    JSONObject j=new JSONObject();
    try{
      j.put("lens","back").put("height",1080).put("fps",30).put("mic",true);
      JSONArray ar=new JSONArray();
      for(int i=0;i<keys.length;i++){j.put(keys[i],initial[i]);if(i!=1)ar.put(keys[i]);}
      j.put("autoKeys",ar);
    }catch(JSONException e){throw new IllegalStateException(e);}
    return j;
 }
 Studio(Main main){a=main;prefs=a.getSharedPreferences("studio",0);a.mode=prefs.getInt("mode",0);}
 int d(int x){return a.dp(x);}
 LinearLayout row(){LinearLayout r=new LinearLayout(a);r.setGravity(CENTER_VERTICAL);return r;}
 LinearLayout col(){LinearLayout c=row();c.setOrientation(1);return c;}
 GradientDrawable bg(int color,int radius){
    GradientDrawable g=new GradientDrawable();g.setColor(color);g.setCornerRadius(d(radius));return g;
 }
 void pad(View v,int x,int y){v.setPadding(d(x),d(y),d(x),d(y));}
 void add(LinearLayout parent,View child,int gap){
    LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(-1,-2);p.topMargin=d(gap);parent.addView(child,p);
 }
 void grow(LinearLayout p,View v){p.addView(v,new LinearLayout.LayoutParams(0,-2,1));}
 TextView text(String s,int size,int color){
    TextView t=a.label(s,size);t.setTextColor(color);t.setLineSpacing(0,1.08f);return t;
 }
 Button pill(String s,Runnable action){
    Button b=a.button(s,orange);b.setMinWidth(0);b.setMinimumWidth(0);b.setTextSize(14);pad(b,14,9);
    b.setOnClickListener(v->action.run());return b;
 }
 Button circle(LinearLayout p,String name,String glyph,Runnable action){
    Button b=pill("",action);b.setContentDescription(name);pad(b,0,0);
    GradientDrawable g=bg(0xaa343434,32);g.setStroke(d(1),0x32ffffff);b.setBackground(g);
    LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(d(46),d(46));lp.leftMargin=d(8);p.addView(b,lp);
    icon(b,glyph);return b;
 }
 void icon(Button b,String s){
    if(s.equals(b.getTag()))return;b.setTag(s);Bitmap m=Bitmap.createBitmap(d(46),d(46),Bitmap.Config.ARGB_8888);
    Canvas c=new Canvas(m);c.scale(m.getWidth()/46f,m.getHeight()/46f);
    Paint p=new Paint(1);p.setColor(Color.WHITE);p.setStyle(Paint.Style.STROKE);p.setStrokeCap(Paint.Cap.ROUND);p.setStrokeWidth(2.3f);
    switch(s){
      case "wifi":
        p.setStrokeWidth(2.4f);for(int r=6;r<=16;r+=5)c.drawArc(23-r,31-r,23+r,31+r,224,92,false,p);
        p.setStyle(Paint.Style.FILL);c.drawCircle(23,31,1.9f,p);break;
      case "gear":
        c.drawCircle(23,23,8,p);c.drawCircle(23,23,3,p);p.setStrokeWidth(4);
        for(int i=0;i<8;i++){c.drawLine(23,14,23,12,p);c.rotate(45,23,23);}break;
      case "mic":case "mute":
        c.drawRoundRect(19,12,27,26,4,4,p);c.drawArc(15,14,31,30,0,180,false,p);c.drawLine(23,30,23,34,p);
        if(s.equals("mute"))c.drawLine(12,12,34,34,p);break;
      case "lock":c.drawRoundRect(15,21,31,33,3,3,p);c.drawArc(18,11,28,27,180,180,false,p);break;
      case "tune":
        for(int i=0;i<3;i++){int x=i==1?28:18,y=15+i*8;c.drawLine(12,y,x-3,y,p);c.drawLine(x+3,y,34,y,p);c.drawCircle(x,y,2.6f,p);}break;
      case "eye":c.drawOval(11,16,35,30,p);c.drawCircle(23,23,4,p);c.drawLine(13,12,33,34,p);break;
      default:p.setStyle(Paint.Style.FILL);p.setTypeface(Typeface.DEFAULT_BOLD);p.setTextAlign(Paint.Align.CENTER);p.setTextSize(22);c.drawText(s,23,23-(p.ascent()+p.descent())/2,p);
    }
    b.setForeground(new BitmapDrawable(a.getResources(),m));
 }
 void addCenterButton(){LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(-2,-2);p.topMargin=d(10);pad(a.start,24,10);home.addView(a.start,p);} void mount(){
    Window w=a.getWindow();if(android.os.Build.VERSION.SDK_INT>=30)w.setDecorFitsSystemWindows(false);
    WindowManager.LayoutParams attrs=w.getAttributes();
    attrs.layoutInDisplayCutoutMode=android.os.Build.VERSION.SDK_INT>=30?WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS:WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES;
    w.setAttributes(attrs);
    w.setStatusBarColor(0);w.setNavigationBarColor(0);
    stage=new FrameLayout(a);
    GradientDrawable shade=new GradientDrawable(GradientDrawable.Orientation.TL_BR,new int[]{0xff42474f,0xff131313});
    shade.setGradientType(GradientDrawable.RADIAL_GRADIENT);shade.setGradientCenter(.14f,0);stage.setBackground(shade);
    a.preview=new TextureView(a);a.preview.setAlpha(0);stage.addView(a.preview);
    FrameLayout safe=new FrameLayout(a);stage.addView(safe);
    overlay=col();safe.addView(overlay);
    LinearLayout bar=row();add(overlay,bar,0);
    title=text("",14,-1);title.setTypeface(Typeface.DEFAULT_BOLD);title.setGravity(START|CENTER_VERTICAL);grow(bar,title);
    info=circle(bar,"Довідка","?",()->{if(live)a.mic.performClick();else open(2);});
    settings=circle(bar,"Налаштування","gear",()->open(0));
    network=circle(bar,"Підключення","wifi",()->{if(live)a.stop();else open(1);});
    LinearLayout alerts=col();alerts.addView(new View(a),0,0);add(overlay,alerts,0);
    ScrollView center=new ScrollView(a);center.setFillViewport(true);
    overlay.addView(center,new LinearLayout.LayoutParams(-1,0,1));
    home=col();home.setGravity(CENTER);center.addView(home);
    View devices=new View(a){
      protected void onDraw(Canvas c){
        Paint p=new Paint(1);p.setColor(0xff999999);p.setStrokeWidth(d(4));p.setStyle(Paint.Style.STROKE);
        c.scale(getWidth()/76f,getHeight()/56f);p.setStrokeWidth(4);
        c.save();c.clipOutRect(40,13,76,56);c.drawRoundRect(5,6,61,48,5,5,p);c.restore();c.drawRoundRect(46,19,71,50,4,4,p);c.drawLine(55,45,62,45,p);
      }};
    home.addView(devices,new LinearLayout.LayoutParams(d(76),d(56)));
    headline=text("Відкрийте Camero Studio на ПК",19,-1);headline.setTypeface(Typeface.DEFAULT_BOLD);add(home,headline,12);
    a.addresses=text("",16,0xffbbbbbb);a.addresses.setMaxWidth(d(440));home.addView(a.addresses);
    a.start=pill("",()->{});addCenterButton();
    a.state=text("",14,0xffcccccc);add(home,a.state,4);
    message=text("",14,-1);message.setBackground(bg(0x99000000,14));add(overlay,message,4);message.setVisibility(View.GONE);quick=row();quick.setGravity(CENTER);
    HorizontalScrollView rail=new HorizontalScrollView(a);rail.setFillViewport(true);rail.addView(quick);add(overlay,rail,0);
    for(String[] pair:new String[][]{{"wide","0.5×"},{"back","1×"},{"front","Передня"}}){
        Button b=pill(pair[1],()->a.edit("lens",pair[0]));a.keys.put(b,new String[]{"lens",pair[0]});
        LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(-2,-2);lp.rightMargin=d(4);quick.addView(b,lp);
    }
    circle(quick,"Затемнити екран","lock",this::dim);
    circle(quick,"Керування камерою","tune",()->open(3));
    circle(quick,"Сховати кнопки","eye",()->show(false));
    safe.setOnClickListener(v->{if(live)show(hidden);});
    overlay.setOnClickListener(v->{if(live)show(false);});
    sheet=new FrameLayout(a);sheet.setBackgroundColor(0x88000000);stage.addView(sheet);sheet.setOnClickListener(v->close());
    panel=col();panel.setGravity(TOP);panel.setClickable(true);panel.setBackground(bg(0xff19191b,26));sheet.addView(panel);
    LinearLayout top=row();add(panel,top,0);
    done=text("",19,-1);done.setGravity(START);done.setTypeface(Typeface.DEFAULT_BOLD);grow(top,done);
    Button finish=pill("Готово",this::close);finish.setTextColor(orange);finish.setBackgroundColor(0);top.addView(finish);
    scroll=new ScrollView(a);add(panel,scroll,4);body=col();scroll.addView(body);
    setup(alerts);sheet.setVisibility(View.GONE);
    stage.setOnApplyWindowInsetsListener((v,i)->{
        android.view.DisplayCutout cut=i.getDisplayCutout();
        safe.setPadding(Math.max(i.getSystemWindowInsetLeft(),cut==null?0:cut.getSafeInsetLeft()),
          Math.max(i.getSystemWindowInsetTop(),cut==null?0:cut.getSafeInsetTop()),
          Math.max(i.getSystemWindowInsetRight(),cut==null?0:cut.getSafeInsetRight()),
          Math.max(i.getSystemWindowInsetBottom(),cut==null?0:cut.getSafeInsetBottom()));
        sheet.setPadding(safe.getPaddingLeft(),safe.getPaddingTop(),safe.getPaddingRight(),safe.getPaddingBottom());
        sheet.post(this::layout);return i;});
    safe.addOnLayoutChangeListener((v,l,t,r,b,ol,ot,or,ob)->{
        shade.setGradientRadius(Math.max(r-l,b-t)*.88f);layout();});
    a.setContentView(stage);stage.post(this::immersive);
 }
 void immersive(){
    Window w=a.getWindow();
    if(android.os.Build.VERSION.SDK_INT>=30){
        WindowInsetsController controller=w.getInsetsController();
        if(controller!=null){
            controller.setSystemBarsBehavior(WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);
            controller.hide(WindowInsets.Type.systemBars());
        }
    }else w.getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_LAYOUT_STABLE|View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN|View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION|View.SYSTEM_UI_FLAG_FULLSCREEN|View.SYSTEM_UI_FLAG_HIDE_NAVIGATION|View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY);
 }
 LinearLayout[] cards=new LinearLayout[7];
 LinearLayout card(int n,String s){
    LinearLayout c=col();cards[n]=c;add(body,c,14);c.setBackground(bg(0xff28282b,22));pad(c,15,14);
    TextView t=text(s,17,-1);t.setTypeface(Typeface.DEFAULT_BOLD);t.setGravity(START);add(c,t,0);return c;
 }
 Button action(LinearLayout parent,String s,Runnable run){
    Button b=pill(s,run);b.setBackground(bg(0xff363639,16));b.setTextColor(orange);add(parent,b,7);return b;
 }
 void setup(LinearLayout alerts){
    LinearLayout c=card(0,"Підключення");modes=row();add(c,modes,4);
    for(int i=0;i<3;i++){
        int n=i;Button b=pill(channels[i],()->{
            if(a.mode==n)return;
            if(a.server!=null)a.stop();
            a.mode=n;prefs.edit().putInt("mode",n).apply();sync();
        });pad(b,2,6);grow(modes,b);
    }
    link=action(c,"",()->{close();a.start.performClick();});
    c=card(1,"Відео");action(c,"Керування камерою",()->open(3));
    a.group(c,"Роздільність","height",new String[]{"720p","1080p","4K"},new String[]{"720","1080","2160"});
    a.group(c,"Кадри за секунду","fps",new String[]{"30","60"},new String[]{"30","60"});
    a.group(c,"Об’єктив","lens",new String[]{"Основна","Надширока","Передня"},new String[]{"back","wide","front"});
    a.mic=pill("",()->{});add(c,a.mic,4);a.stats=text("",13,0xffcccccc);add(c,a.stats,0);
    c=card(2,"Профілі");LinearLayout slots=row();add(c,slots,4);
    for(int i=1;i<=4;i++){int k=i;grow(slots,pill(""+i,()->{slot=k;select(slots,k-1);}));}select(slots,0);
    save=action(c,"Зберегти",()->{prefs.edit().putString("p"+slot,a.params.toString()).apply();toast("Профіль "+slot+" збережено");});
    apply=action(c,"Застосувати",()->{
        try{restore(new JSONObject(prefs.getString("p"+slot,"")));}catch(Exception e){toast("Спочатку збережіть профіль");}
    });
    c=card(3,"Інтерфейс");hide=action(c,"",()->{prefs.edit().putBoolean("hide",!prefs.getBoolean("hide",false)).apply();sync();});
    action(c,"Заводські налаштування",()->restore(defaults()));
    c=card(4,"Camero 1.0.15 · 13");new Updates(a,c,alerts);
    c=card(5,"Як підключитися");
    String[][] guide={{"USB","Установіть UsbDk на ПК. Під’єднайте телефон кабелем для передачі даних і дозвольте Camero доступ до USB."},{"Wi-Fi","Підключіть телефон і ПК до однієї мережі Wi-Fi."},{"Підтвердження","Відкрийте Camero Studio на ПК. На телефоні натисніть «Підключити» й звірте код."},{"Жести","Торкніться відео, щоб сховати кнопки. Двічі торкніться затемненого екрана, щоб повернути перегляд."}};
    for(String[] item:guide){
        TextView h=text(item[0],15,orange);h.setGravity(START);pad(h,0,0);add(c,h,12);
        TextView note=text(item[1],15,0xffdddddd);note.setGravity(START);pad(note,0,0);add(c,note,4);
    }
    a.usbLog=text("USB · ще немає подій",13,-1);a.usbLog.setTextIsSelectable(true);
    action(c,"Діагностика USB",()->a.usbLog.setVisibility(a.usbLog.isShown()?View.GONE:View.VISIBLE));
    add(c,a.usbLog,4);a.usbLog.setVisibility(View.GONE);
    c=card(6,"Параметри камери");tabs=row();HorizontalScrollView h=new HorizontalScrollView(a);h.addView(tabs);add(c,h,4);
    for(int i=0;i<labels.length;i++){int k=i;tabs.addView(pill(labels[i],()->{index=k;tune();}));}
    LinearLayout line=row();add(c,line,10);value=text("",27,-1);grow(line,value);value.setOnClickListener(v->input());
    auto=pill("AUTO",()->adjust(current(),!automatic(keys[index])));line.addView(auto);
    circle(line,"Скинути","↺",()->adjust(initial[index],index!=1));
    scale=new SeekBar(a){
      final Paint p=new Paint(1);
      protected synchronized void onDraw(Canvas c){
        float y=getHeight()/2f,h=d(10),w=getWidth();
        p.setColor(0xff101010);c.drawRoundRect(0,y-h,w,y+h,h,h,p);
        float right=2*h+Math.max(0,w-2*h)*getProgress()/Math.max(1,getMax());
        p.setColor(isEnabled()?orange:0xff555555);c.drawRoundRect(0,y-h,right,y+h,h,h,p);
        p.setColor(0x99ffffff);int dots=Math.max(2,(int)(w/d(16)));
        for(int i=0;i<dots;i++)c.drawCircle(h+(w-2*h)*i/(dots-1),y,d(1),p);
      }
    };scale.setPadding(d(10),0,d(10),0);
    c.addView(scale,-1,d(48));
    scale.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener(){
        public void onStartTrackingTouch(SeekBar b){}
        public void onStopTrackingTouch(SeekBar b){adjust(min[index]+b.getProgress()*step[index],false);}
        public void onProgressChanged(SeekBar b,int p,boolean user){if(user)value.setText(format(min[index]+p*step[index]));}
    });
    hint=text("",14,0xffcccccc);add(c,hint,0);
    action(c,"Усе автоматично",()->a.edit("autoKeys",new JSONArray(Arrays.asList(keys))));
 }
 void select(LinearLayout line,int k){
    for(int i=0;i<line.getChildCount();i++){Button b=(Button)line.getChildAt(i);LinearLayout.LayoutParams lp=(LinearLayout.LayoutParams)b.getLayoutParams();lp.leftMargin=i==0?0:d(line==tabs?8:6);b.setLayoutParams(lp);b.setBackground(bg(i==k?orange:0xff38383a,24));b.setTextColor(i==k?Color.BLACK:Color.WHITE);}
 }
 void restore(JSONObject j){
    try{
      j.put("lens",Modes.choose(a.availableLenses,j.optString("lens")));
      a.audio=j.optBoolean("mic")&&a.checkSelfPermission(android.Manifest.permission.RECORD_AUDIO)==0;j.put("mic",a.audio);
      a.params=j;if(!live)j.keys().forEachRemaining(a.overrides::add);else a.publish();a.refresh();toast("Застосовано");
    }catch(Exception e){toast("Не вдалося застосувати профіль");}
 }
 void toast(String s){Toast.makeText(a,s,Toast.LENGTH_SHORT).show();}
 boolean automatic(String k){
    JSONArray ar=a.params.optJSONArray("autoKeys");if(ar==null)return false;
    for(int i=0;i<ar.length();i++)if(k.equals(ar.optString(i)))return true;return false;
 }
 double current(){return a.params.optDouble(keys[index],initial[index]);}
 String format(double x){return String.format(Locale.ROOT,step[index]<1?"%.2f":"%.0f",x);}
 void adjust(double x,boolean on){
    if(!Double.isFinite(x)||x<min[index]||x>max[index]){toast("Значення поза межами");return;}
    try{
      JSONArray ar=new JSONArray();
      for(int i=0;i<keys.length;i++){
        boolean paired=(index==4||index==5)&&(i==4||i==5);
        if((i==index||paired)?on:automatic(keys[i]))ar.put(keys[i]);
      }
      a.params.put(keys[index],x);if(!live)a.overrides.add(keys[index]);a.edit("autoKeys",ar);
    }catch(Exception e){toast("Помилка значення");}
 }
 void input(){
    android.widget.EditText t=new EditText(a);t.setInputType(12290);t.setText(format(current()));t.selectAll();
    new AlertDialog.Builder(a).setTitle(labels[index]+" · "+format(min[index])+" … "+format(max[index])).setView(t)
      .setPositiveButton("Задати",(dlg,n)->{try{adjust(Double.parseDouble(t.getText().toString().replace(',','.')),false);}catch(Exception e){toast("Введіть число");}})
      .setNegativeButton("Скасувати",null).show();
 }
 volatile boolean manual,white;
 void tune(){
    if(page!=3||scale.isPressed())return;
    select(tabs,index);boolean on=automatic(keys[index]);
    boolean enabled=index==6?white:index==4||index==5?manual:index!=3||!manual||automatic("iso")&&automatic("shutter");
    auto.setEnabled(enabled||!on);value.setEnabled(enabled);scale.setEnabled(enabled);
    auto.setBackground(bg(on?orange:0xffcccccc,24));value.setText(on?"Авто":format(current()));
    scale.setContentDescription(labels[index]);scale.setMax((int)Math.round((max[index]-min[index])/step[index]));scale.setProgress((int)Math.round((current()-min[index])/step[index]));
    hint.setText(enabled?new String[]{"Мбіт/с","Кратність збільшення","Від близького до далекого","Компенсація EV","ISO та витримка перемикаються разом","1/с · залежить від FPS та ISO","Орієнтовна температура у К"}[index]:!live?"Підключіть камеру для перевірки режиму":index==3?"Увімкніть автоматичну витримку":"Ручний режим недоступний");
 }
 void layout(){
    FrameLayout safe=sheet;int x=safe.getWidth()-safe.getPaddingLeft()-safe.getPaddingRight(),y=safe.getHeight()-safe.getPaddingTop()-safe.getPaddingBottom();
    if(x<=0||y<=0)return;
    boolean wide=x>=d(600)&&x>y;pad(overlay,x<d(360)?10:wide?24:18,y<d(400)?8:16);
    pad(panel,x<d(360)?10:16,12);
    int width=Math.min(x,d(wide?412:540)),height=wide?y:Math.min(y-d(8),d(page==3?420:page==1?282:650));
    FrameLayout.LayoutParams lp=(FrameLayout.LayoutParams)panel.getLayoutParams();
    int gravity=wide?END|CENTER_VERTICAL:BOTTOM|CENTER_HORIZONTAL;
    if(lp.width!=width||lp.height!=height||lp.gravity!=gravity)panel.setLayoutParams(new FrameLayout.LayoutParams(width,height,gravity));
 }
 void open(int n){
    page=n;overlay.removeCallbacks(fade);
    for(int i=0;i<cards.length;i++)cards[i].setVisibility((n==0&&i<5||n==1&&i==0||n==2&&i==5||n==3&&i==6)?View.VISIBLE:View.GONE);
    done.setText(new String[]{"Налаштування","Підключення","Довідка","Керування камерою"}[n]);
    sheet.setVisibility(View.VISIBLE);layout();scroll.scrollTo(0,0);sync();
    panel.setAlpha(0);panel.animate().alpha(1).setDuration(160).start();
 }
 void close(){sheet.setVisibility(View.GONE);show(true);}
 final Runnable fade=()->show(false);
 void show(boolean visible){
    hidden=!visible&&live;overlay.setVisibility(hidden?View.INVISIBLE:View.VISIBLE);overlay.removeCallbacks(fade);
    if(live&&!hidden&&!sheet.isShown()&&prefs.getBoolean("hide",false))overlay.postDelayed(fade,5000);
 }
 View black;
 void dim(){
    if(black!=null)return;black=new View(a);black.setBackgroundColor(Color.BLACK);stage.addView(black);
    WindowManager.LayoutParams p=a.getWindow().getAttributes();p.screenBrightness=.01f;a.getWindow().setAttributes(p);
    GestureDetector detector=new GestureDetector(a,new GestureDetector.SimpleOnGestureListener(){
        public boolean onDown(android.view.MotionEvent e){return true;}
        public boolean onDoubleTap(android.view.MotionEvent e){restoreLight();return true;}
    });
    black.setOnTouchListener((v,e)->detector.onTouchEvent(e));
 }
 void restoreLight(){
    if(black==null)return;stage.removeView(black);black=null;
    WindowManager.LayoutParams p=a.getWindow().getAttributes();p.screenBrightness=-1;a.getWindow().setAttributes(p);show(true);
 }
 void sync(){
    boolean before=live;live=a.active!=null;boolean listening=a.server!=null;
    if(!live){message.setVisibility(View.GONE);manual=white=false;restoreLight();}
    title.setText(live?"●  "+(a.client!=null&&a.client.getInetAddress().isLoopbackAddress()?"USB":"Wi-Fi")+" · "+a.params.optInt("height")+"p · "+a.params.optInt("fps"):"●  "+(listening?"ПОШУК ПК":"НЕ ПІДКЛЮЧЕНО"));
    home.setVisibility(live?View.GONE:View.VISIBLE);quick.setVisibility(live?View.VISIBLE:View.GONE);
    ((View)home.getParent()).setVisibility(live?View.INVISIBLE:View.VISIBLE);
    if(before!=live){close();show(true);}
    icon(info,live?a.audio?"mic":"mute":"?");icon(network,live?"×":"wifi");
    info.setContentDescription(live?"Мікрофон":"Довідка");network.setContentDescription(live?"Зупинити":"Підключення");
    String label=listening?"Зупинити":"Підключити · "+channels[a.mode];link.setText(label);a.start.setText(label);
    if(!listening){a.addresses.setText(a.mode==1?"Під’єднайте телефон через USB.":a.mode==2?"Виберіть одну мережу Wi-Fi на обох пристроях.":"Під’єднайте телефон через USB або виберіть Wi-Fi в меню підключення.");a.state.setText("");}
    select(modes,a.mode);hide.setText("Ховати кнопки через 5 с · "+(prefs.getBoolean("hide",false)?"Так":"Ні"));tune();
 }
}
