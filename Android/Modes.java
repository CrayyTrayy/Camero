package ua.camero.studio;

import android.hardware.camera2.*;
import android.hardware.camera2.params.StreamConfigurationMap;
import android.media.*;
import android.graphics.SurfaceTexture;
import android.util.*;
import java.util.*;
import org.json.*;

// Bit index = lens * 6 + height * 2 + frame-rate index.
final class Modes {
 static final List<String> lenses=Arrays.asList("back","wide","front");
 static final List<Integer> heights=Arrays.asList(720,1080,2160);
 final String[] ids=new String[3];
 int mask;
 Modes(CameraManager manager)throws Exception{
    idsFor(manager,ids);
    // Keep the old format packet for earlier desktop clients.
    try{probe(manager);}catch(Exception ignored){mask=-1;}
 }
 static int discover(CameraManager manager)throws Exception{return idsFor(manager,new String[3]);}
 int lensMask(){return bits(ids);}
 static int bits(String[] ids){
    int value=0;
    for(int i=0;i<ids.length;i++)if(ids[i]!=null)value|=1<<i;
    return value;
 }
 static boolean has(int available,String lens){
    int index=lenses.indexOf(lens);
    return index>=0&&(available&(1<<index))!=0;
 }
 static String choose(int available,String lens){
    if(available==0||has(available,lens))return lens;
    return lenses.get(Integer.numberOfTrailingZeros(available));
 }
 private static int idsFor(CameraManager manager,String[] ids)throws Exception{
    float shortest=Float.MAX_VALUE,main=0;
    for(String id:manager.getCameraIdList()){
        CameraCharacteristics ch=manager.getCameraCharacteristics(id);
        int[] caps=ch.get(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES);
        if(caps!=null&&!Arrays.stream(caps).anyMatch(c->c==CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES_BACKWARD_COMPATIBLE))continue;
        Integer face=ch.get(CameraCharacteristics.LENS_FACING);
        if(face==null)continue;
        if(face==0&&ids[2]==null)ids[2]=id;
        if(face!=1)continue;
        float[] lengths=ch.get(CameraCharacteristics.LENS_INFO_AVAILABLE_FOCAL_LENGTHS);
        SizeF sensor=ch.get(CameraCharacteristics.SENSOR_INFO_PHYSICAL_SIZE);
        float focal=lengths!=null&&lengths.length>0&&sensor!=null&&sensor.getWidth()>0?lengths[0]/sensor.getWidth():0;
        if(ids[0]==null){ids[0]=id;main=focal;}
        else if(focal>0&&focal<main*.85f&&focal<shortest){ids[1]=id;shortest=focal;}
    }
    return bits(ids);
 }
 private void probe(CameraManager manager)throws Exception{
    MediaCodec codec=MediaCodec.createEncoderByType("video/avc");
    MediaCodecInfo.VideoCapabilities avc;
    try{avc=codec.getCodecInfo().getCapabilitiesForType("video/avc").getVideoCapabilities();}
    finally{codec.release();}
    for(int l=0;l<3;l++){
        if(ids[l]==null)continue;
        CameraCharacteristics ch=manager.getCameraCharacteristics(ids[l]);
        StreamConfigurationMap map=ch.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP);
        Range<Integer>[] ranges=ch.get(CameraCharacteristics.CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES);
        if(map==null||ranges==null||map.getOutputSizes(MediaCodec.class)==null||map.getOutputSizes(SurfaceTexture.class)==null)continue;


        for(int h:heights){
            Size size=new Size(h*16/9,h);
            if(!Arrays.asList(map.getOutputSizes(MediaCodec.class)).contains(size))continue;
            long duration=map.getOutputMinFrameDuration(MediaCodec.class,size);
            for(int f:new int[]{30,60}){
                if(duration*f>1005000000L||previewSize(map,f)==null||!avc.areSizeAndRateSupported(size.getWidth(),h,f))continue;
                for(Range<Integer> r:ranges)if(r.getUpper()==f)mask|=1<<(l*6+heights.indexOf(h)*2+(f==60?1:0));
            }
        }
    }
 }
 static Size previewSize(StreamConfigurationMap map,int fps){
    Size[] sizes=map.getOutputSizes(SurfaceTexture.class);
    if(sizes==null)return null;
    return Arrays.stream(sizes)
        .filter(size->map.getOutputMinFrameDuration(SurfaceTexture.class,size)*fps<=1005000000L)
        .min(Comparator.comparingInt(size->Math.abs(size.getWidth()-1280)+Math.abs(size.getHeight()-720)))
        .orElse(null);
 }
}
