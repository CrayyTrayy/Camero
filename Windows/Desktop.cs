using System.Buffers.Binary;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Text.Json;
using NAudio.Wave;

sealed class Desktop:Form
{
    readonly Link link=new();
    CancellationTokenSource stop=new();
    Task connections=Task.CompletedTask;
    readonly ComboBox route=Selector("Авто · спочатку USB","Тільки USB","Тільки Wi-Fi");
    readonly TextBox ip=new(){Width=248,PlaceholderText="Автопошук або IPv4 iPhone",BackColor=Color.FromArgb(42,51,67),ForeColor=Color.White,BorderStyle=BorderStyle.FixedSingle};
    readonly Button reconnect=new(){Text="Повторити пошук",Width=248,Height=34,FlatStyle=FlatStyle.Flat};
    readonly PictureBox preview=new(){Dock=DockStyle.Fill,SizeMode=PictureBoxSizeMode.Zoom,BackColor=Color.FromArgb(9,13,18)};
    readonly Label status=new(){Dock=DockStyle.Top,Height=100,Font=new Font("Segoe UI",14,FontStyle.Bold),ForeColor=Color.Aquamarine};
    readonly Label details=new(){Dock=DockStyle.Bottom,Height=100,Padding=new Padding(0,10,0,0)};
    readonly FlowLayoutPanel tools=new(){Dock=DockStyle.Right,Width=296,AutoScroll=true,FlowDirection=FlowDirection.TopDown,WrapContents=false,Padding=new Padding(16,0,0,0)};
    readonly ComboBox mode=Selector("1080p · 60","1080p · 30","720p · 60","720p · 30","4K · 60","4K · 30");
    readonly ComboBox lens=Selector("Основна","Надширока","Фронтальна");
    readonly ComboBox format=Selector("NV12 · швидкий","RGB24 · сумісність");
    readonly CheckBox mic=new(){Text="Мікрофон iPhone",Checked=true,AutoSize=true};
    readonly CheckBox monitor=new(){Text="Слухати у Windows",AutoSize=true};
    readonly CheckBox show=new(){Text="Перегляд · 10 FPS",Checked=true,AutoSize=true};
    readonly Button start=new(){Text="Увімкнути камеру",Width=248,Height=46,FlatStyle=FlatStyle.Flat,BackColor=Color.Aquamarine,ForeColor=Color.Black};
    readonly System.Windows.Forms.Timer tick=new(){Interval=250};
    readonly Dictionary<string,NumericUpDown> numbers=new();
    Direct? output;
    nint camera;
    int height=1080,width=1920,fps=60,old;
    long last=Environment.TickCount64;
    string rate="—";
    volatile bool visible=true;
    Bitmap? pending;
    WaveOutEvent? wave;
    BufferedWaveProvider? audio;
    readonly object soundLock=new();
    volatile bool listen;
    string issue="";
    static ComboBox Selector(params string[] entries){
        var control=new ComboBox{DropDownStyle=ComboBoxStyle.DropDownList,Width=248,FlatStyle=FlatStyle.Flat,ForeColor=Color.White,BackColor=Color.FromArgb(42,51,67)};
        control.Items.AddRange(entries);control.SelectedIndex=0;return control;
    }
    void Title(string text)=>tools.Controls.Add(new Label{Text=text,AutoSize=true,ForeColor=Color.LightSteelBlue,Margin=new Padding(3,9,0,2)});
    void Number(string id,string name,decimal min,decimal max,decimal value,decimal step){
        var n=new NumericUpDown{Minimum=min,Maximum=max,Value=value,Increment=step,DecimalPlaces=step<1?2:0,Width=86,BackColor=Color.FromArgb(42,51,67),ForeColor=Color.White,BorderStyle=BorderStyle.FixedSingle};
        numbers[id]=n;
        var row=new Panel{Width=248,Height=30};
        n.Dock=DockStyle.Right;row.Controls.Add(n);
        row.Controls.Add(new Label{Text=name,AutoSize=true,Location=new Point(0,2)});
        tools.Controls.Add(row);n.ValueChanged+=(_,_)=>Apply();
    }
    public static void Start(){
        var thread=new Thread(()=>{
            Application.SetHighDpiMode(HighDpiMode.PerMonitorV2);
            Application.EnableVisualStyles();
            Application.Run(new Desktop());
        });
        thread.SetApartmentState(ApartmentState.STA);thread.Start();thread.Join();
    }
    Desktop(){
        #if CABLE_LAB
        Opacity=0;ShowInTaskbar=false;
        if(Environment.GetEnvironmentVariable("CAMERO_LAB_HEIGHT")=="2160"){
            mode.SelectedIndex=4;height=2160;width=3840;
        }
#endif
        Text="Camero Studio 0.4";Font=new Font("Segoe UI",10);BackColor=Color.FromArgb(21,26,34);ForeColor=Color.White;
        Padding=new Padding(24);MinimumSize=new Size(860,640);ClientSize=new Size(1150,810);
        StartPosition=FormStartPosition.CenterScreen;
        Controls.Add(preview);Controls.Add(status);Controls.Add(details);Controls.Add(tools);
        Title("Підключення");tools.Controls.Add(route);tools.Controls.Add(ip);tools.Controls.Add(reconnect);
        start.Margin=new Padding(3,14,3,4);
        tools.Controls.Add(start);
        Title("Формат виходу");tools.Controls.Add(format);
        Title("Роздільність і FPS");tools.Controls.Add(mode);
        Title("Камера iPhone");tools.Controls.Add(lens);
        Number("bitrate","Бітрейт, Мбіт/с",2,90,16,1);
        Number("zoom","Зум",1,8,1,0.1m);
        Number("focus","Фокус (−1 авто)",-1,1,-1,0.05m);
        Number("bias","EV (авто ISO)",-3,3,0,0.1m);
        Number("iso","ISO (0 авто)",0,2000,0,25);
        Number("shutter","Витримка 1/",30,2000,120,10);
        Number("kelvin","Баланс K (0 авто)",0,9000,0,100);
        tools.Controls.Add(mic);tools.Controls.Add(monitor);tools.Controls.Add(show);
        Title("Після запуску виберіть\nCamero Camera у відеодзвінку.");
        mode.SelectedIndexChanged+=(_,_)=>{
            height=new[]{1080,1080,720,720,2160,2160}[mode.SelectedIndex];
            width=height*16/9;fps=mode.SelectedIndex%2==0?60:30;
            numbers["bitrate"].Value=(height==2160?35:height==1080?10:5)*(fps==60?1.6m:1);
            Apply();
        };
        format.SelectedIndexChanged+=(_,_)=>Apply();
        lens.SelectedIndexChanged+=(_,_)=>Apply();mic.CheckedChanged+=(_,_)=>Apply();
        monitor.CheckedChanged+=(_,_)=>{listen=monitor.Checked;if(!listen)StopAudio();};
        show.CheckedChanged+=(_,_)=>{visible=show.Checked;if(!visible)ClearPreview();};
        start.Click+=(_,_)=>{if(camera==0){Apply();EnableCamera();}else DisableCamera();};
        link.Audio=ReceiveAudio;
        tick.Tick+=(_,_)=>UpdateStatus();tick.Start();
        route.SelectedIndexChanged+=(_,_)=>Connect();
        reconnect.Click+=(_,_)=>Connect();
        ip.KeyDown+=(_,e)=>{if(e.KeyCode==Keys.Enter){e.SuppressKeyPress=true;Connect();}};
        Shown+=(_,_)=>{Restart();Connect();};
        FormClosing+=(_,_)=>{tick.Stop();stop.Cancel();listen=false;StopAudio();DisableCamera();ClearPreview();};
    }
    void Connect(){
        int selected=route.SelectedIndex;
        ip.Enabled=selected!=1;
        string address=ip.Enabled?ip.Text.Trim():"";
#if CABLE_LAB
        string? test=Environment.GetEnvironmentVariable("CAMERO_LAB_MODE");
        if(test=="wifi"||test=="auto"||test=="manual"){address=test=="manual"?"127.0.0.1":"";selected=test=="auto"?0:2;}
        else selected=1;
#endif
        var previous=stop;previous.Cancel();
        stop=new CancellationTokenSource();
        var ct=stop.Token;var running=connections;
        connections=Task.Run(async()=>{
            try{await running;}catch(Exception e){issue=e.Message;}finally{previous.Dispose();}
            if(!ct.IsCancellationRequested)await link.Run(selected,address,ct);
        });
    }
    void Apply(){
        numbers["shutter"].Enabled=numbers["iso"].Value>0;
        numbers["bias"].Enabled=!numbers["shutter"].Enabled;
        var settings=numbers.ToDictionary(x=>x.Key,x=>(object)x.Value.Value);
        settings["height"]=height;settings["fps"]=fps;settings["mic"]=mic.Checked;
        settings["lens"]=new[]{"back","wide","front"}[lens.SelectedIndex];
        link.Control(JsonSerializer.SerializeToUtf8Bytes(settings));
    }
    void Restart(){DisableCamera();Apply();EnableCamera();}
    void EnableCamera(){
        issue="";
        try{
            bool fast=format.SelectedIndex==0;
            camera=fast?Camera.scCreateNV12(width,height,fps):Camera.scCreateCamera(width,height,fps);
            if(camera==0){issue="Закрийте інший екземпляр Camero та джерело камери у програмі дзвінків.";return;}
            output=new Direct(link,camera,width,height,fps,fast,Preview);
            output.Start();mode.Enabled=format.Enabled=false;start.Text="Зупинити вихід";
        }catch(Exception e){issue=e.Message;DisableCamera();}
    }
    void DisableCamera(){
        output?.Dispose();output=null;
        if(camera!=0)Camera.scDeleteCamera(camera);
        camera=0;mode.Enabled=format.Enabled=true;start.Text="Увімкнути вихід";
        ClearPreview();
    }
    void ClearPreview(){
        Interlocked.Exchange(ref pending,null)?.Dispose();
        var previous=preview.Image;preview.Image=null;previous?.Dispose();
    }
    void UpdateStatus(){
        using var doc=JsonDocument.Parse(link.Status);var s=doc.RootElement;
        var kind=s.GetProperty("link").GetString();var connected=!string.IsNullOrEmpty(kind);
        string code=link.Match;
#if CABLE_LAB
        Console.WriteLine(JsonSerializer.Serialize(new{code,kind,frames=link.Delivered,engine=link.Engine,error=issue+link.DecoderError}));
#endif
        status.Text=code!=""?"Підтвердьте на iPhone код    "+code:connected?"●  iPhone · "+kind+(kind=="Wi-Fi"?"  "+link.Address:""):"Camero   /   пошук iPhone\n"+s.GetProperty("mux").GetString()+"  "+link.Network;
        long now=Environment.TickCount64;int n=link.Delivered;
        if(now-last>=1000){rate=((n-old)*1000.0/(now-last)).ToString("F1");old=n;last=now;}
        int ms=s.GetProperty("rtt").GetInt32();
        details.Text=(connected?$"{width} × {height}  ·  {rate} FPS  ·  {link.Engine}  ·  RTT {(ms<0?"—":ms+" мс")}\n{link.Report}":"На iPhone відкрийте Camero та натисніть «Підключити».\nДля Wi-Fi можна ввести адресу iPhone і натиснути «Повторити пошук».")+"\n"+issue+" "+link.DecoderError;
        if(!connected||!visible){ClearPreview();return;}
        var image=Interlocked.Exchange(ref pending,null);
        if(image!=null){var previous=preview.Image;preview.Image=image;previous?.Dispose();}
    }
    [DllImport("libyuv")]static extern unsafe int NV12Scale(byte* y,int sy,byte* uv,int suv,int w,int h,byte* dest,int dy,byte* duv,int stride,int dw,int dh,int filter);
    [DllImport("libyuv")]static extern unsafe int NV12ToARGB(byte* y,int sy,byte* uv,int suv,nint d,int stride,int w,int h);
    readonly byte[] small=new byte[640*360*3/2];
    unsafe void Preview(byte[] yuv){
        if(!visible||pending!=null)return;
        fixed(byte* src=yuv,dst=small){
            if(NV12Scale(src+1,width,src+1+width*height,width,width,height,dst,640,dst+640*360,640,640,360,0)!=0)return;
            var img=new Bitmap(640,360,PixelFormat.Format32bppArgb);
            var bits=img.LockBits(new Rectangle(0,0,640,360),ImageLockMode.WriteOnly,PixelFormat.Format32bppArgb);
            NV12ToARGB(dst,640,dst+640*360,640,bits.Scan0,bits.Stride,640,360);
            img.UnlockBits(bits);
            Interlocked.Exchange(ref pending,img)?.Dispose();
        }
    }
    void StopAudio(){lock(soundLock){wave?.Dispose();wave=null;audio=null;}}
    void ReceiveAudio(byte[] packet){
        if(!listen||packet.Length<7||packet.Length>65541)return;
        int sr=BinaryPrimitives.ReadInt32BigEndian(packet.AsSpan(1));if(sr<8000||sr>96000)return;
        lock(soundLock){
            if(!listen)return;
            try{
                if(audio?.WaveFormat.SampleRate!=sr){
                    StopAudio();
                    audio=new BufferedWaveProvider(new WaveFormat(sr,16,1)){BufferDuration=TimeSpan.FromMilliseconds(220),DiscardOnBufferOverflow=true};
                    wave=new WaveOutEvent{DesiredLatency=75,NumberOfBuffers=3};wave.Init(audio);wave.Play();
                }
                audio.AddSamples(packet,5,packet.Length-5);
            }catch(Exception e){issue=e.Message;listen=false;StopAudio();}
        }
    }
}

