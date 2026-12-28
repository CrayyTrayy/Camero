using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Shapes;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI;
using System.Globalization;
using System.Runtime.InteropServices.WindowsRuntime;
using Windows.Storage.Streams;
using Windows.Graphics.Imaging;
using Windows.Storage;
using Windows.Graphics;
using Windows.UI;
using Path=System.IO.Path;
namespace Camero;
public sealed partial class MainWindow:Window {
 readonly StudioViewModel vm=new();
 static readonly SolidColorBrush orange=B(255,87,20),light=B(197,197,197),dark=B(16,16,16),panel=B(37,37,37),white=B(245,245,245);
 static SolidColorBrush B(byte r,byte? g=null,byte? b=null)=>new(Color.FromArgb(255,r,g??r,b??r));
 static readonly (string id,string name,double lo,double hi,double step,string hint)[] specs=[
 ("bitrate","Бітрейт",2,90,1,"Мбіт/с. AUTO знижує швидкість, якщо передача не встигає."),
 ("zoom","Зум",1,8,.1,"AUTO кадрує найбільше обличчя на ПК."),
 ("focus","Фокус",0,1,.01,"Позиція лінзи. AUTO постійно фокусує об’єктив."),
 ("bias","Експозиція",-3,3,.1,"EV. AUTO оцінює яскравість кадру."),
 ("iso","ISO",25,3200,1,"Чутливість сенсора. Високі значення додають шум."),
 ("shutter","Витримка",30,4000,1,"1/с. Витримка обмежується частотою кадрів."),
 ("kelvin","Баланс білого",2000,9000,50,"Температура в кельвінах. AUTO адаптується до освітлення.")];
 readonly List<Action> updates=new();
 readonly List<Button> nav=new();
 readonly DispatcherTimer timer=new(){Interval=TimeSpan.FromMilliseconds(100)};
 readonly WriteableBitmap bitmap=new(640,360);
 int section,frames,decoded,shown;
 string rates="";
 void Present(object? sender,object args){
    if(vm.link.Connected==""||!vm.show||!vm.Enabled)return;
    vm.Drawing=Interlocked.Exchange(ref vm.Frame,null);
    if(vm.Drawing is not {} data)return;
    using var stream=bitmap.PixelBuffer.AsStream();stream.Write(data);bitmap.Invalidate();
    if(Preview.Source==null)Preview.Source=bitmap;
    shown++;vm.Drawing=null;
 }
 long last=Environment.TickCount64,bytes;
 string[] routes=["Авто","USB","Wi-Fi"],lenses=["Основна","Надширока","Передня"];
 Button ButtonFor(string title,Action action,string hint="",bool active=false){
    var b=new Button{Content=title,Background=active?orange:light,Foreground=dark};
    b.Click+=(_,_)=>action();ToolTipService.SetToolTip(b,hint==""?title:hint);return b;
 }
 Button Icon(string glyph,string hint,Action action,bool active=false){
    var b=ButtonFor("",action,hint,active);b.Padding=new Thickness(0);b.Width=b.Height=44;b.CornerRadius=new CornerRadius(28);
    b.Content=new FontIcon{Glyph=glyph,FontSize=18};return b;
 }
 static TextBlock Text(string s,double size=13)=>new(){Text=s,FontSize=size,Foreground=white,VerticalAlignment=VerticalAlignment.Center,TextWrapping=TextWrapping.Wrap};
 static StackPanel Row()=>new(){Orientation=Orientation.Horizontal,Spacing=7,VerticalAlignment=VerticalAlignment.Center};
 static Border Card(UIElement ui)=>new(){Child=ui,Background=panel,CornerRadius=new CornerRadius(19),Padding=new Thickness(13)};
 public MainWindow(){
    InitializeComponent();AppWindow.SetIcon(Path.Combine(AppContext.BaseDirectory,"Camero.ico"));ExtendsContentIntoTitleBar=true;SetTitleBar(TitleBar);
    AppWindow.TitleBar.ButtonForegroundColor=Colors.White;
    AppWindow.TitleBar.ButtonBackgroundColor=Colors.Transparent;
    var area=Microsoft.UI.Windowing.DisplayArea.GetFromWindowId(AppWindow.Id,Microsoft.UI.Windowing.DisplayAreaFallback.Primary).WorkArea;
    if(AppWindow.Presenter is Microsoft.UI.Windowing.OverlappedPresenter presenter){presenter.PreferredMinimumWidth=790;presenter.PreferredMinimumHeight=570;}
    AppWindow.Resize(new SizeInt32(Math.Min(area.Width,1390),Math.Min(area.Height,910)));
    if(Environment.GetCommandLineArgs().Contains("--screens"))Root.Loaded+=CaptureScreens;
    for(int i=0;i<48;i++){
        double a=i*Math.PI/24;var dot=new Ellipse{Width=7,Height=7,Fill=i<8?orange:i%4==0?light:B(57)};
        Canvas.SetLeft(dot,73+67*Math.Sin(a));Canvas.SetTop(dot,73-67*Math.Cos(a));Orbit.Children.Add(dot);
    }
    Orbit.Children.Add(new FontIcon{Glyph="\uE714",FontSize=45,Margin=new Thickness(54,54,0,0),Foreground=light});
    string[] names=["Камера","Підключення","Профілі","Налаштування","Мікрофон"];
    string[] glyphs=["\uE714","\uE701","\uE8B7","\uE713","\uE720"];
    for(int i=0;i<names.Length;i++){int j=i;var b=Icon(glyphs[i],names[i],()=>{section=j;Render();});nav.Add(b);Rail.Children.Add(b);}
    All.Click+=(_,_)=>{vm.S.autoKeys=specs.Select(x=>x.id).ToHashSet();vm.Apply();Render();};
    vm.Refresh=Render;
    Root.SizeChanged+=(_,e)=>{
        Side.Width=e.NewSize.Width<1120?342:416;
        Left.Visibility=e.NewSize.Width<910?Visibility.Collapsed:Visibility.Visible;
        
    };
    vm.Restart();if(!Environment.GetCommandLineArgs().Contains("--screens"))vm.Connect();Render();timer.Tick+=(_,_)=>Tick();timer.Start();CompositionTarget.Rendering+=Present;
    var tray=new Tray(this);
    Closed+= (_,_)=>{tray.Dispose();CompositionTarget.Rendering-=Present;timer.Stop();vm.Dispose();};
 }
 async void CaptureScreens(object sender,RoutedEventArgs args){
    Root.Loaded-=CaptureScreens;
    await Task.Delay(1500);
    for(int i=0;i<nav.Count;i++){
       ((Microsoft.UI.Xaml.Automation.Provider.IInvokeProvider)new Microsoft.UI.Xaml.Automation.Peers.ButtonAutomationPeer(nav[i])).Invoke();
       await Task.Delay(600);
       var image=new RenderTargetBitmap();await image.RenderAsync(Root);
       using var stream=new InMemoryRandomAccessStream();
       var png=await BitmapEncoder.CreateAsync(BitmapEncoder.PngEncoderId,stream);
       png.SetPixelData(BitmapPixelFormat.Bgra8,BitmapAlphaMode.Premultiplied,(uint)image.PixelWidth,(uint)image.PixelHeight,96,96,(await image.GetPixelsAsync()).ToArray());
       await png.FlushAsync();stream.Seek(0);
       using var output=File.Create(Path.Combine(AppContext.BaseDirectory,$"Studio-{i}.png"));
       await stream.AsStreamForRead().CopyToAsync(output);
    }
    async Task Press(Button b){
        ((Microsoft.UI.Xaml.Automation.Provider.IInvokeProvider)new Microsoft.UI.Xaml.Automation.Peers.ButtonAutomationPeer(b)).Invoke();
        await Task.Delay(100);
    }
    await Press(nav[0]);
    var log=new List<string>();
    for(int i=0;i<7;i++){
        var pair=(Grid)Cards.Children[i/2];
        var card=(Grid)((Border)pair.Children[i%2]).Child;
        var column=(StackPanel)card.Children[1];
        var row=(StackPanel)column.Children[3];
        var key=specs[i].id;
        bool before=vm.S.autoKeys.Contains(key);
        await Press((Button)row.Children[0]);
        if(vm.S.autoKeys.Contains(key)==before)throw new InvalidOperationException(key);
        await Press((Button)row.Children[1]);
        if(vm.S.autoKeys.Contains(key)!=before)throw new InvalidOperationException("reset "+key);
        log.Add(key+" AUTO + reset OK");
    }
    await Press(All);
    if(vm.S.autoKeys.Count!=7)throw new InvalidOperationException("All");
    vm.Preset(1,true);vm.S.zoom=3;vm.Preset(1,false);
    if(vm.S.zoom!=1)throw new InvalidOperationException("Preset");
    log.Add("All auto + profile roundtrip OK");
    File.WriteAllLines(Path.Combine(AppContext.BaseDirectory,"ui-check.txt"),log);
    Close();
 }
 void Tick(){
    var link=vm.link;bool online=link.Connected!="";
    Connection.Text=online?"Телефон  /  "+link.Connected:"Немає підключення";
    Empty.Visibility=online&&Preview.Source!=null?Visibility.Collapsed:Visibility.Visible;
    if(!online||!vm.show||!vm.Enabled)Preview.Source=null;
    if(online&&(!vm.show||!vm.Enabled))Empty.Visibility=Visibility.Collapsed;

    Info.Text=link.Match!=""?"Звірте код на телефоні    "+link.Match:string.Join("   ·   ",new[]{online?rates+"\n"+link.Report:link.Message,link.DecoderError,vm.FormatNotice,vm.issue}.Where(x=>x!=""));
    long now=Environment.TickCount64;
    if(now-last>=1000){
        Stat0.Text=online?((link.Delivered-frames)*1000d/(now-last)).ToString("0"):"—";
        Stat1.Text=link.Latency>=0?link.Latency+" мс":"—";
        Stat2.Text=online?((link.Bytes-bytes)*.008/(now-last)).ToString("0.0"):"—";
        Stat3.Text=online&&link.Live.TryGetValue("thermal",out double th)?new[]{"Норма","Тепло","Гаряче","Критично"}[Math.Clamp((int)th,0,3)]:"—";
        var cap=link.Live.GetValueOrDefault("capture");
        rates=$"Захоплення {cap:0}  ·  Декодер {(link.Decoded-decoded)*1000d/(now-last):0}  ·  Перегляд {shown*1000d/(now-last):0}  ·  Вихід {Stat0.Text} к/с";
        if(online)try{File.AppendAllText(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"Camero","metrics.log"),$"{DateTimeOffset.Now:O} {link.Connected} {vm.S.height}p{vm.S.fps} {rates} {Stat1.Text} {Stat3.Text} {Environment.WorkingSet/1048576} MiB {link.Engine}\n");}catch(IOException){}
        decoded=link.Decoded;shown=0;
        last=now;frames=link.Delivered;bytes=link.Bytes;
    }
    foreach(var update in updates)update();
 }
 void Render(){
    Cards.Children.Clear();updates.Clear();Left.Children.Clear();Right.Children.Clear();Center.Children.Clear();
    for(int i=0;i<nav.Count;i++){nav[i].Background=i==section?orange:panel;nav[i].Foreground=i==section?dark:light;}
    All.Visibility=section==0?Visibility.Visible:Visibility.Collapsed;
    Heading.Text=new[]{"Камера","Підключення","Профілі","Налаштування","Мікрофон"}[section];
    void Go(int i){section=i;Render();}
    Left.Children.Add(ButtonFor(routes[vm.Route]+"  ⌄",()=>Go(1),"Спосіб підключення"));
    Left.Children.Add(ButtonFor((vm.S.height==2160?"4K":vm.S.height+"p")+" · "+vm.S.fps,()=>Go(3),"Формат відео"));
    var mic=Icon(vm.S.mic?"\uE720":"\uE74F","Мікрофон телефона",()=>{vm.S.mic=!vm.S.mic;vm.Apply();Render();});
    Center.Children.Add(mic);
    var record=Icon(vm.Recording?"\uE71A":"\uEA3B",vm.Recording?"Зупинити запис":"Записати оригінал H.264 та WAV у Відео",()=>{vm.ToggleRecord();Render();},true);
    record.Width=record.Height=56;Center.Children.Add(record);
    Center.Children.Add(Icon("\uE767","Слухати мікрофон",()=>{vm.Listen();Render();},vm.listen));
    Right.Children.Add(ButtonFor(vm.Enabled?"Камера увімкнена":"Увімкнути камеру",()=>{vm.Enabled=!vm.Enabled;vm.Restart();Render();},"Віртуальна камера DirectShow",vm.Enabled));
    if(section==4){AudioPanel();}else if(section==0){
        for(int i=0;i<7;i+=2){
            var grid=new Grid{ColumnSpacing=10};grid.ColumnDefinitions.Add(new());
            if(i<6)grid.ColumnDefinitions.Add(new());
            grid.Children.Add(Parameter(i));
            if(i<6){var second=Parameter(i+1);Grid.SetColumn(second,1);grid.Children.Add(second);}
            Cards.Children.Add(grid);
        }
    }else if(section==1){
        Choose("Канал",routes,vm.Route,i=>{vm.Route=i;vm.Connect();});
        var ip=Input(vm.Address);ip.Width=230;ip.PlaceholderText="IPv4 або автопошук";
        Cards.Children.Add(Card(ip));
        Cards.Children.Add(ButtonFor("Повторити пошук",()=>{vm.Address=ip.Text.Trim();vm.Connect();}));
        Cards.Children.Add(Text("Android та iOS: виберіть Wi-Fi. Для автопошуку залиште поле порожнім. Якщо телефон не знайдено, введіть його IPv4 і натисніть «Повторити пошук». USB-модем Android також працює через Wi-Fi у цьому меню."));
    }else if(section==2){
        for(int i=1;i<=4;i++){int slot=i;var col=new StackPanel{Spacing=12};col.Children.Add(Text("Профіль 0"+slot,20));var row=Row();
        row.Children.Add(ButtonFor("Зберегти",()=>vm.Preset(slot,true)));row.Children.Add(ButtonFor("Застосувати",()=>vm.Preset(slot,false),"Відновити параметри профілю",true));col.Children.Add(row);Cards.Children.Add(Card(col));}
    }else{
        Choose("Об’єктив",lenses,Array.IndexOf(new[]{"back","wide","front"},vm.S.lens),i=>{vm.S.lens=new[]{"back","wide","front"}[i];vm.Apply();});
        Choose("Роздільність",["720p","1080p","4K"],Array.IndexOf(new[]{720,1080,2160},vm.S.height),i=>{vm.S.height=new[]{720,1080,2160}[i];vm.Restart();});
        Choose("Кадри за секунду",["30","60"],vm.S.fps==30?0:1,i=>{vm.S.fps=i==0?30:60;vm.Restart();});
        Choose("Вихід",["NV12","RGB24"],vm.Fast?0:1,i=>{vm.Fast=i==0;vm.Restart();});
        Choose("Попередній перегляд",["Так","Ні"],vm.show?0:1,i=>{vm.show=i==0;vm.Frame=null;vm.Apply();});
        Cards.Children.Add(ButtonFor("Заводські налаштування",()=>{vm.Mic.Set(new());vm.S=new();vm.Route=0;vm.Fast=vm.show=true;vm.Address="";vm.Restart();vm.Connect();Render();}));
    }
 }
 void AudioPanel(){
    var m=vm.Mic;var o=m.Options;
    var panelBody=new StackPanel{Spacing=10};
    var controls=Row();
    controls.Children.Add(ButtonFor(vm.S.mic?"Мік. · увімк.":"Мік. · вимк.",()=>{vm.S.mic=!vm.S.mic;vm.Apply();Render();},"Передача звуку з телефона",vm.S.mic));
    controls.Children.Add(ButtonFor(o.Enabled?"Кабель · увімк.":"Кабель · вимк.",()=>{m.Set(m.Options with{Enabled=!m.Options.Enabled});Render();},"Надсилати звук у віртуальний мікрофон",o.Enabled));
    panelBody.Children.Add(controls);
    var meter=Row();meter.Spacing=4;
    for(int i=0;i<28;i++)meter.Children.Add(new Border{Width=6,Height=18,CornerRadius=new CornerRadius(3),Background=dark});
    panelBody.Children.Add(meter);
    var status=Text("");panelBody.Children.Add(status);Cards.Children.Add(Card(panelBody));
    updates.Add(()=>{
        double db=vm.S.mic&&m.Recent?20*Math.Log10(Math.Max(0.00001,m.Peak)):-100;
        for(int i=0;i<28;i++)((Border)meter.Children[i]).Background=db>-60+i*60/28.0?(i>=24?orange:light):dark;
        status.Text=(db<=-96?"—":db.ToString("0")+" дБFS")+"   ·   "+(!vm.S.mic?"Мікрофон вимкнено":!m.Recent?"Немає сигналу телефона":!m.Options.Enabled?"Кабель вимкнено":m.Status)+" "+m.MonitorStatus+" "+m.SaveError;
    });
    void Setting(string title,int min,int max,int value,string units,string hint,Action<int> set){
        var col=new StackPanel{Spacing=8};
        var label=Text("",15);col.Children.Add(label);
        var rail=new Grid{Height=22,Background=dark,CornerRadius=new CornerRadius(11)};
        var fill=new Border{HorizontalAlignment=HorizontalAlignment.Left,Background=orange,CornerRadius=new CornerRadius(11)};
        rail.Children.Add(fill);col.Children.Add(rail);
        void Paint(){label.Text=title+"   "+(value==-65?"Вимк.":value+units);fill.Width=Math.Max(0,rail.ActualWidth*(value-min)/(max-min));}
        void Move(PointerRoutedEventArgs e){
            int v=min+(int)Math.Round((max-min)*Math.Clamp(e.GetCurrentPoint(rail).Position.X/Math.Max(1,rail.ActualWidth),0,1));
            if(v!=value){value=v;set(v);Paint();}
        }
        bool drag=false;
        rail.SizeChanged+=(_,_)=>Paint();Paint();
        rail.PointerPressed+=(_,e)=>{drag=true;rail.CapturePointer(e.Pointer);Move(e);e.Handled=true;};
        rail.PointerMoved+=(_,e)=>{if(drag)Move(e);};
        rail.PointerReleased+=(_,e)=>{drag=false;rail.ReleasePointerCapture(e.Pointer);};
        rail.PointerCaptureLost+=(_,_)=>drag=false;
        ToolTipService.SetToolTip(col,hint);Cards.Children.Add(Card(col));
    }
    Cards.Children.Add(ButtonFor("Голос · без обрізання",()=>{m.Set(m.Options with{Gain=0,Level=90,Gate=-65});Render();},"0 дБ, гучність 90%, поріг вимкнено"));
    if(o.Gate>-35)Cards.Children.Add(Text("Високий поріг може приглушити тихі склади. Спробуйте режим «Голос» або зменште поріг."));
    Setting("Чутливість",-12,30,o.Gain," дБ","Цифрове підсилення перед шумовим порогом",v=>m.Set(m.Options with{Gain=v}));
    Setting("Гучність виходу",0,100,o.Level," %","Рівень мікрофона в програмах і записі",v=>m.Set(m.Options with{Level=v}));
    Setting("Шумовий поріг",-65,-15,o.Gate," дБFS","Приглушення тихих звуків. Ліворуч — вимкнено",v=>m.Set(m.Options with{Gate=v}));
    Setting("Гучність навушників",0,100,o.Monitor," %","Лише для прослуховування",v=>m.Set(m.Options with{Monitor=v}));
    Cards.Children.Add(ButtonFor(m.Listen?"Зупинити прослуховування":"Слухати у навушниках",()=>{vm.Listen();Render();},"Незалежно від кабелю",m.Listen));
    Cards.Children.Add(Text("Віртуальний пристрій",17));
    Cards.Children.Add(ButtonFor("Автовибір",()=>{m.Set(m.Options with{Target=""});Render();},"Спочатку віртуальний кабель, потім Steam",o.Target==""));
    try{
        var devices=Microphone.Devices();
        foreach(var d in devices)Cards.Children.Add(ButtonFor(d.name,()=>{m.Set(m.Options with{Target=d.id});Render();},d.name,o.Target==d.id));
        if(devices.Count==0)Cards.Children.Add(Text("Увімкніть пару Steam Streaming Microphone або встановіть сумісний віртуальний кабель."));
    }catch(Exception e){Cards.Children.Add(Text(e.Message));}
    Cards.Children.Add(Text("В OBS чи Discord виберіть Microphone (Steam Streaming Microphone) або CABLE Output для VB-CABLE. Прослуховування не потрібне."));
    Cards.Children.Add(ButtonFor("Скинути звук",()=>{m.Set(new());Render();}));
 }
 void Choose(string label,string[] items,int selected,Action<int> select){
    var c=new StackPanel{Spacing=12};c.Children.Add(Text(label,17));var row=Row();
    for(int i=0;i<items.Length;i++){int j=i;var b=ButtonFor(items[i],()=>{select(j);Render();},items[i],i==selected);b.Padding=new Thickness(10,9,10,9);row.Children.Add(b);}
    c.Children.Add(row);Cards.Children.Add(Card(c));
 }
 static TextBox Input(string value)=>new(){Text=value,Background=dark,Foreground=light,BorderThickness=new Thickness(0),CornerRadius=new CornerRadius(13),Padding=new Thickness(8,3,8,3),FontSize=14,MinWidth=0};
 Border Parameter(int index){
    var p=specs[index];var s=vm.S;
    bool Auto()=>s.autoKeys.Contains(p.id);
    var body=new Grid{ColumnSpacing=10,Height=130};body.ColumnDefinitions.Add(new(){Width=new GridLength(27)});body.ColumnDefinitions.Add(new());
    var track=new Grid{Background=dark,CornerRadius=new CornerRadius(18),Width=26};
    var fill=new Border{Background=orange,CornerRadius=new CornerRadius(18),VerticalAlignment=VerticalAlignment.Bottom};
    track.Children.Add(fill);var ticks=new StackPanel{Spacing=7,HorizontalAlignment=HorizontalAlignment.Center,VerticalAlignment=VerticalAlignment.Center};
    for(int i=0;i<12;i++)ticks.Children.Add(new Ellipse{Width=3,Height=3,Fill=light});
    track.Children.Add(ticks);body.Children.Add(track);
    var col=new StackPanel{Spacing=4};Grid.SetColumn(col,1);body.Children.Add(col);
    var label=Text(p.name);label.Foreground=light;col.Children.Add(label);
    var actual=Text("",23);col.Children.Add(actual);
    string F(double x)=>x.ToString("0.##",CultureInfo.InvariantCulture);
    var field=Input(F(s.Get(p.id)));col.Children.Add(field);
    var actions=Row();col.Children.Add(actions);
    bool blocked()=>p.id=="bias"&&!s.autoKeys.Contains("iso")&&!s.autoKeys.Contains("shutter");
    var auto=ButtonFor("AUTO",()=>{if(Auto())s.autoKeys.Remove(p.id);else s.autoKeys.Add(p.id);vm.Apply();},p.hint);
    auto.FontSize=11;auto.Padding=new Thickness(9,6,9,6);actions.Children.Add(auto);
    var reset=Icon("\uE777","Скинути · "+p.name,()=>{var d=new Settings();s.Set(p.id,d.Get(p.id));if(d.autoKeys.Contains(p.id))s.autoKeys.Add(p.id);else s.autoKeys.Remove(p.id);field.Text=F(s.Get(p.id));vm.Apply();});
    reset.Width=reset.Height=29;((FontIcon)reset.Content).FontSize=13;actions.Children.Add(reset);
    void Set(double value){
        if(!double.IsFinite(value)||blocked())return;
        s.autoKeys.Remove(p.id);s.Set(p.id,Math.Clamp(Math.Round(value/p.step)*p.step,p.lo,p.hi));field.Text=F(s.Get(p.id));vm.Apply();
    }
    void Commit(bool force=false){if((force||field.Text!=F(s.Get(p.id)))&&double.TryParse(field.Text.Replace(',','.'),NumberStyles.Float,CultureInfo.InvariantCulture,out var v))Set(v);field.Text=F(s.Get(p.id));}
    field.LostFocus+=(_,_)=>Commit();field.KeyDown+=(_,e)=>{if(e.Key==Windows.System.VirtualKey.Enter){Commit(true);e.Handled=true;}};
    bool dragging=false;
    void Slide(PointerRoutedEventArgs e){Set(p.lo+(p.hi-p.lo)*(1-e.GetCurrentPoint(track).Position.Y/track.ActualHeight));}
    track.PointerPressed+=(_,e)=>{dragging=true;track.CapturePointer(e.Pointer);Slide(e);e.Handled=true;};
    track.PointerMoved+=(_,e)=>{if(dragging)Slide(e);};
    track.PointerCaptureLost+=(_,_)=>dragging=false;
    track.PointerReleased+=(_,e)=>{dragging=false;track.ReleasePointerCapture(e.Pointer);};
    void Update(){
        var live=vm.link.Live;bool available=vm.link.Connected!=""&&live.ContainsKey(p.id);
        double value=available?live[p.id]:s.Get(p.id);
        actual.Text=blocked()?"ISO + 1/с":Auto()&&!available?"—":(p.id=="shutter"?"1/":"")+F(Math.Round(value,index is 4 or 5 or 6?0:2));
        auto.Background=Auto()?orange:light;
        reset.IsEnabled=!blocked();
        fill.Height=14+116*Math.Clamp(((Auto()?value:s.Get(p.id))-p.lo)/(p.hi-p.lo),0,1);
        field.IsEnabled=auto.IsEnabled=track.IsHitTestVisible=!blocked();
    }
    Update();updates.Add(Update);
    var card=Card(body);ToolTipService.SetToolTip(card,p.hint);return card;
 }
}
