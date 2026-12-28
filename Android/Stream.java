package ua.camero.studio;
import android.hardware.camera2.*;
import android.hardware.camera2.params.*;
import android.graphics.*;
import android.os.*;
import android.media.*;
import android.util.*;
import android.view.*;
import org.json.*;
import java.util.*;
import java.nio.*;
import java.nio.charset.StandardCharsets;

final class Stream implements AutoCloseable {
 final Main app;final Wire wire;final HandlerThread thread=new HandlerThread("Camero capture"); final Handler handler;
 final CameraManager manager;
 volatile boolean closed; volatile JSONObject desired;
 CameraDevice camera; CameraCaptureSession session;MediaCodec encoder; Surface input,view;
 CameraCharacteristics chars;CameraCaptureSession.StateCallback callback;
 int width,height,fps,sensor;boolean front;String lens="";
 long busyUntil;int bitrate;byte[] config=new byte[0];long tick;int frames;boolean micRequested;volatile AudioRecord recorder;
 Stream(Main a,Wire w){
    app=a;wire=w;manager=a.getSystemService(CameraManager.class);thread.start();handler=new Handler(thread.getLooper());
 }
 void recover(){
    handler.post(()->{if(!closed&&desired!=null){
        release();height=0;report("Відновлення відео…");handler.postDelayed(change,250);
    }});
 }
 void update(JSONObject settings){desired=settings;handler.removeCallbacks(change);handler.post(change);}
 final Runnable change=()->{
    if(closed)return;
    try{
        JSONObject j=desired;int h=j.getInt("height"),f=j.getInt("fps");String l=j.getString("lens");
        if(!Arrays.asList(720,1080,2160).contains(h)||f!=30&&f!=60)return;
        if(h!=height||fps!=f||!lens.equals(l)){release();width=h*16/9;height=h;fps=f;lens=l;open();}
        else if(session!=null)apply();
    }catch(Exception e){fail(e);}
 };
 void report(String s){
    app.runOnUiThread(()->{if(!closed&&app.client==wire.socket)app.state.setText(s);});
    try{wire.send(Wire.join(new byte[]{6},s.getBytes(StandardCharsets.UTF_8)));}catch(Exception ex){disconnect();}
 }
 void disconnect(){try{wire.socket.close();}catch(Exception ignored){}}
 void fail(Exception e){if(!closed){release();height=0;report("Камера: "+e.getClass().getSimpleName()+" · виберіть 720p30 або 1080p30");}}
 int generation;
 void open()throws Exception{
    int gen=generation;front=lens.equals("front");String id=null;float best=Float.MAX_VALUE;
    for(String candidate:manager.getCameraIdList()){
        CameraCharacteristics ch=manager.getCameraCharacteristics(candidate);
        Integer facing=ch.get(CameraCharacteristics.LENS_FACING);
        if(facing==null||facing!=(front?0:1))continue;
        StreamConfigurationMap map=ch.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP);
        if(map==null||map.getOutputSizes(MediaCodec.class)==null||!Arrays.asList(map.getOutputSizes(MediaCodec.class)).contains(new Size(width,height)))continue;
        float[] lengths=ch.get(CameraCharacteristics.LENS_INFO_AVAILABLE_FOCAL_LENGTHS);
        float score=lens.equals("wide")&&lengths!=null&&lengths.length>0?lengths[0]:1;
        if(score<best){id=candidate;chars=ch;best=score;}
    }
    if(id==null && height>720){
        JSONObject fallback=new JSONObject(desired.toString());
        fallback.put("height",height==2160?1080:720).put("fps",30).put("lens","back");
        wire.send(Wire.join(new byte[]{7},fallback.toString().getBytes(StandardCharsets.UTF_8)));
        report("Перехід на сумісний формат");return;
    }
    if(id==null)throw new IllegalArgumentException();
    sensor=chars.get(CameraCharacteristics.SENSOR_ORIENTATION);
    MediaFormat format=MediaFormat.createVideoFormat("video/avc",width,height);
    bitrate=rate();format.setInteger(MediaFormat.KEY_BIT_RATE,bitrate);
    format.setInteger(MediaFormat.KEY_FRAME_RATE,fps);format.setInteger(MediaFormat.KEY_I_FRAME_INTERVAL,1);
    format.setInteger(MediaFormat.KEY_COLOR_FORMAT,MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface);
    format.setInteger(MediaFormat.KEY_MAX_B_FRAMES,0);
    encoder=MediaCodec.createEncoderByType("video/avc");encoder.configure(format,null,null,MediaCodec.CONFIGURE_FLAG_ENCODE);
    input=encoder.createInputSurface();encoder.start();
    manager.openCamera(id,new CameraDevice.StateCallback(){
        public void onOpened(CameraDevice d){
            if(gen!=generation||closed){d.close();return;}
            camera=d;
            try{
                SurfaceTexture texture=app.preview.getSurfaceTexture();if(texture==null)throw new IllegalStateException();
                Size size=Arrays.stream(chars.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP).getOutputSizes(SurfaceTexture.class))
                    .min(Comparator.comparingInt(s->Math.abs(s.getWidth()-1280)+Math.abs(s.getHeight()-720))).get();
                texture.setDefaultBufferSize(size.getWidth(),size.getHeight());view=new Surface(texture);
                d.createCaptureSession(Arrays.asList(input,view),new CameraCaptureSession.StateCallback(){
                    public void onConfigured(CameraCaptureSession cs){
                        if(closed||gen!=generation){cs.close();return;}
                        session=cs;try{apply();tick=SystemClock.elapsedRealtime();frames=0;handler.post(drain);}catch(Exception e){fail(e);}
                    }
                    public void onConfigureFailed(CameraCaptureSession cs){if(gen==generation)fail(new IllegalArgumentException());}
                },handler);
            }catch(Exception e){fail(e);}
        }
        public void onDisconnected(CameraDevice d){d.close();if(gen==generation)disconnect();}
        public void onError(CameraDevice d,int code){onDisconnected(d);}
    },handler);
 }
 boolean auto(String key){JSONArray a=desired.optJSONArray("autoKeys");if(a!=null)for(int i=0;i<a.length();i++)if(key.equals(a.optString(i)))return true;return false;}
 int rate(){return (int)(1e6*Math.max(2,Math.min(90,auto("bitrate")?(height==2160?42:height==1080?14:6)*(fps==60?1:.7):desired.optDouble("bitrate",12))));}
 void apply()throws Exception{
    CaptureRequest.Builder b=camera.createCaptureRequest(CameraDevice.TEMPLATE_RECORD);
    b.addTarget(input);b.addTarget(view);
    Range<Integer> range=Arrays.stream(chars.get(CameraCharacteristics.CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES))
        .min(Comparator.comparingInt(r->Math.abs(r.getUpper()-fps)*100+Math.abs(r.getLower()-fps))).get();
    b.set(CaptureRequest.CONTROL_AE_TARGET_FPS_RANGE,range);
    int[] modes=chars.get(CameraCharacteristics.CONTROL_AF_AVAILABLE_MODES);
    Float near=chars.get(CameraCharacteristics.LENS_INFO_MINIMUM_FOCUS_DISTANCE);
    if(!auto("focus")&&near!=null&&near>0&&Arrays.stream(modes).anyMatch(m->m==0)){
        b.set(CaptureRequest.CONTROL_AF_MODE,0);
        b.set(CaptureRequest.LENS_FOCUS_DISTANCE,(float)(near*(1-Math.max(0,Math.min(1,desired.optDouble("focus",.5))))));
    }else if(Arrays.stream(modes).anyMatch(m->m==3))b.set(CaptureRequest.CONTROL_AF_MODE,3);
    Range<Integer> ev=chars.get(CameraCharacteristics.CONTROL_AE_COMPENSATION_RANGE);
    Rational step=chars.get(CameraCharacteristics.CONTROL_AE_COMPENSATION_STEP);
    if(ev!=null&&step!=null&&step.doubleValue()>0)b.set(CaptureRequest.CONTROL_AE_EXPOSURE_COMPENSATION,ev.clamp((int)Math.round((auto("bias")?0:desired.optDouble("bias"))/step.doubleValue())));
    Rect r=chars.get(CameraCharacteristics.SENSOR_INFO_ACTIVE_ARRAY_SIZE);
    double zoom=auto("zoom")?1:Math.max(1,Math.min(chars.get(CameraCharacteristics.SCALER_AVAILABLE_MAX_DIGITAL_ZOOM),desired.optDouble("zoom",1)));
    int dx=(int)((r.width()-r.width()/zoom)/2),dy=(int)((r.height()-r.height()/zoom)/2);
    b.set(CaptureRequest.SCALER_CROP_REGION,new Rect(r.left+dx,r.top+dy,r.right-dx,r.bottom-dy));
    session.setRepeatingRequest(b.build(),null,handler);
    if(rate()!=bitrate){bitrate=rate();Bundle p=new Bundle();p.putInt(MediaCodec.PARAMETER_KEY_VIDEO_BITRATE,bitrate);encoder.setParameters(p);}
    micRequested=desired.optBoolean("mic",true);
    audio();
    report(height+"p · "+range.getUpper()+" к/с · H.264 · "+(recorder==null?"без звуку":"мікрофон"));
 }
 static byte[] bytes(ByteBuffer b){if(b==null)return new byte[0];byte[] a=new byte[b.remaining()];b.get(a);return a;}
 final Runnable drain=new Runnable(){
    public void run(){
        if(closed||encoder==null)return;
        try{
            MediaCodec.BufferInfo info=new MediaCodec.BufferInfo();
            for(int k=0;k<5;k++){
                int idx=encoder.dequeueOutputBuffer(info,0);
                if(idx==MediaCodec.INFO_OUTPUT_FORMAT_CHANGED){
                    MediaFormat f=encoder.getOutputFormat();
                    config=Wire.join(bytes(f.getByteBuffer("csd-0")),bytes(f.getByteBuffer("csd-1")));continue;
                }
                if(idx<0)break;
                byte[] data=bytes(encoder.getOutputBuffer(idx));encoder.releaseOutputBuffer(idx,false);
                if((info.flags&MediaCodec.BUFFER_FLAG_CODEC_CONFIG)!=0||data.length==0)continue;
                boolean key=(info.flags&MediaCodec.BUFFER_FLAG_KEY_FRAME)!=0;
                long before=SystemClock.elapsedRealtime();wire.send(key?Wire.join(new byte[]{1},config,data):Wire.join(new byte[]{2},data));frames++;if(SystemClock.elapsedRealtime()-before>85)busyUntil=SystemClock.elapsedRealtime()+1200;
            }
            long now=SystemClock.elapsedRealtime();
            if(now-tick>=500){
                if(auto("bitrate")){
                    int next=now<busyUntil?Math.max(2000000,bitrate*8/10):Math.min(rate(),bitrate+250000);
                    if(next!=bitrate){
                        Bundle update=new Bundle();update.putInt(MediaCodec.PARAMETER_KEY_VIDEO_BITRATE,next);
                        try{encoder.setParameters(update);bitrate=next;}catch(IllegalArgumentException ignored){}
                    }
                }
                int screen=app.getWindowManager().getDefaultDisplay().getRotation()*90;
                int rotation=(sensor+(front?screen:-screen)+360)%360;
                JSONObject j=new JSONObject().put("android",1).put("capture",frames*1000.0/(now-tick)).put("rotation",rotation).put("bitrate",bitrate/1e6);
                frames=0;tick=now;
                wire.send(Wire.join(new byte[]{8},j.toString().getBytes(StandardCharsets.UTF_8)));
                app.runOnUiThread(()->{
                    TextureView t=app.preview;float w=t.getWidth(),h=t.getHeight();if(w<=0||h<=0)return;
                    float aspect=rotation%180==0?16f/9:9f/16;
                    Matrix m=new Matrix();m.setRotate(-screen,w/2,h/2);
                    float rw=screen%180==0?w:h,rh=screen%180==0?h:w;
                    m.postScale(Math.min(w,h*aspect)/rw,Math.min(h,w/aspect)/rh,w/2,h/2);t.setTransform(m);
                });
                if((app.audio&&micRequested)!=(recorder!=null))audio();
            }
            handler.postDelayed(this,4);
        }catch(Exception e){disconnect();}
    }
 };
 void audio(){
    if(!app.audio||!micRequested){stopAudio();return;}
    if(recorder!=null||app.checkSelfPermission(android.Manifest.permission.RECORD_AUDIO)!=0)return;
    try{
        int min=AudioRecord.getMinBufferSize(48000,16,2);
        AudioRecord a=new AudioRecord(MediaRecorder.AudioSource.VOICE_RECOGNITION,48000,16,2,Math.max(9600,min*2));
        recorder=a;a.startRecording();
        new Thread(()->{
            byte[] buf=new byte[1920];
            try{while(recorder==a&&!closed){
                int n=a.read(buf,0,buf.length);if(n<=0)break;
                if(recorder==a&&app.audio)wire.send(ByteBuffer.allocate(n+5).put((byte)3).putInt(48000).put(buf,0,n).array());
            }}catch(Exception ex){if(recorder==a)disconnect();}
        },"Camero PCM").start();
    }catch(Exception e){stopAudio();}
 }
 void stopAudio(){AudioRecord a=recorder;recorder=null;if(a!=null){try{a.stop();}catch(Exception ignored){}a.release();}}
 void release(){
    generation++;handler.removeCallbacks(drain);stopAudio();
    if(session!=null)session.close();session=null;
    if(camera!=null)camera.close();camera=null;
    if(encoder!=null)encoder.release();encoder=null;
    if(input!=null)input.release();input=null;
    if(view!=null)view.release();view=null;config=new byte[0];
 }
 public void close(){closed=true;disconnect();handler.post(()->{release();thread.quitSafely();});}
}