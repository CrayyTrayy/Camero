#define NOMINMAX
#include <windows.h>
#include <algorithm>
#include <new>
#include <cstring>
extern "C" {
#include <libavcodec/avcodec.h>
#include <libavutil/hwcontext.h>
}

struct Video {
    AVCodecContext* ctx=nullptr;
    AVFrame* frame=av_frame_alloc();
    AVFrame* host=av_frame_alloc();
    AVPacket* pkt=av_packet_alloc();
    int w,h;
    ~Video(){
        av_packet_free(&pkt);av_frame_free(&host);av_frame_free(&frame);
        avcodec_free_context(&ctx);
    }
    static AVPixelFormat selectDevice(AVCodecContext*,const AVPixelFormat* types){
        for(;*types!=AV_PIX_FMT_NONE;++types)
            if(*types==AV_PIX_FMT_D3D11)return *types;
        return AV_PIX_FMT_NONE;
    }
    bool start(int width,int height,bool gpu){
        w=width;h=height;
        auto codec=avcodec_find_decoder(AV_CODEC_ID_H264);
        if(!codec||!pkt||!host||!frame)return false;
        ctx=avcodec_alloc_context3(codec);
        if(!ctx)return false;
        ctx->width=w;ctx->height=h;
        ctx->max_pixels=4096LL*2304;
        ctx->flags|=AV_CODEC_FLAG_LOW_DELAY;
        ctx->thread_type=FF_THREAD_SLICE;
        ctx->thread_count=gpu?1:4;
        if(gpu){
            if(av_hwdevice_ctx_create(&ctx->hw_device_ctx,AV_HWDEVICE_TYPE_D3D11VA,nullptr,nullptr,0)<0)return false;
            ctx->get_format=selectDevice;
        }
        return avcodec_open2(ctx,codec,nullptr)>=0;
    }
    bool copy(AVFrame* f,unsigned char* dst){
        if(f->width!=w||f->height!=h)return false;
        if(f->format==AV_PIX_FMT_D3D11){
            if(av_hwframe_transfer_data(host,f,0)<0)return false;
            f=host;
        }
        if(f->width!=w||f->height!=h||!f->data[0]||!f->data[1])return false;
        for(int y=0;y<h;y++)memcpy(dst+y*w,f->data[0]+y*f->linesize[0],w);
        dst+=w*h;
        if(f->format==AV_PIX_FMT_NV12){
            for(int y=0;y<h/2;y++)memcpy(dst+y*w,f->data[1]+y*f->linesize[1],w);
        }else if((f->format==AV_PIX_FMT_YUV420P||f->format==AV_PIX_FMT_YUVJ420P)&&f->data[2]){
            for(int y=0;y<h/2;y++){
                auto u=f->data[1]+y*f->linesize[1],v=f->data[2]+y*f->linesize[2];
                for(int x=0;x<w/2;x++){dst[2*x]=u[x];dst[2*x+1]=v[x];}
                dst+=w;
            }
        }else return false;
        return true;
    }
    HRESULT feed(unsigned char* bytes,int size,unsigned char* dst){
        if(av_new_packet(pkt,size)<0)return E_OUTOFMEMORY;
        memcpy(pkt->data,bytes,size);
        int r=avcodec_send_packet(ctx,pkt);
        av_packet_unref(pkt);
        if(r<0)return E_FAIL;
        bool done=false;
        for(;;){
            r=avcodec_receive_frame(ctx,frame);
            if(r==AVERROR(EAGAIN))return done?S_OK:S_FALSE;
            if(r<0)return E_FAIL;
            done=copy(frame,dst);av_frame_unref(frame);
            if(!done)return E_FAIL;
        }
    }
};
extern "C" __declspec(dllexport) HRESULT OpenDecoder(int w,int h,int fps,int gpu,Video** result){
    if(!result||w<=0||h<=0||w>4096||h>2304||(w&1)||(h&1)||fps<=0)return E_INVALIDARG;
    *result=nullptr;
    auto d=new(std::nothrow) Video;
    if(!d)return E_OUTOFMEMORY;
    if(!d->start(w,h,gpu!=0)){delete d;return E_FAIL;}
    *result=d;return S_OK;
}
extern "C" __declspec(dllexport) HRESULT Decode(Video* d,unsigned char* p,int length,unsigned char* out){
    if(!d||!p||!out||length<6||length>12000000)return E_INVALIDARG;
    return d->feed(p+1,length-1,out+1);
}
extern "C" __declspec(dllexport) void CloseDecoder(Video* d){delete d;}

