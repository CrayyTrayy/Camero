#define NOMINMAX
#include <windows.h>
#include <d3d11.h>
#include <d3d10.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mferror.h>
#include <mftransform.h>
#include <wmcodecdsp.h>
#include <codecapi.h>
#include <wrl/client.h>
#include <algorithm>
#include <cstring>
using Microsoft::WRL::ComPtr;
#define TRY(x) do { HRESULT hr_=(x); if(FAILED(hr_))return hr_; }while(0)

struct Decoder {
    ComPtr<IMFTransform> mft;
    ComPtr<IMFSample> sample;
    ComPtr<IMFMediaBuffer> buffer;
    UINT32 width,height,pitch,rows;
    LONGLONG tick,duration;
    ComPtr<ID3D11Device> gpu;
    ComPtr<ID3D11DeviceContext> context;
    ComPtr<IMFDXGIDeviceManager> manager;
    ComPtr<ID3D11Texture2D> staging, previous;
    UINT previousHeight=0;
    bool provides=false;
    HRESULT acceleration(){
        UINT token=0;
        TRY(D3D11CreateDevice(nullptr,D3D_DRIVER_TYPE_HARDWARE,nullptr,D3D11_CREATE_DEVICE_VIDEO_SUPPORT,nullptr,0,D3D11_SDK_VERSION,&gpu,nullptr,&context));
        ComPtr<ID3D10Multithread> mt;
        TRY(context.As(&mt));mt->SetMultithreadProtected(TRUE);
        TRY(MFCreateDXGIDeviceManager(&token,&manager));
        TRY(manager->ResetDevice(gpu.Get(),token));
        return mft->ProcessMessage(MFT_MESSAGE_SET_D3D_MANAGER,(ULONG_PTR)manager.Get());
    }
    HRESULT download(IMFSample* video,BYTE* output){
        ComPtr<IMFMediaBuffer> b;
        TRY(video->GetBufferByIndex(0,&b));
        ComPtr<IMFDXGIBuffer> dx;
        TRY(b.As(&dx));
        ComPtr<ID3D11Texture2D> frame;
        TRY(dx->GetResource(IID_PPV_ARGS(&frame)));
        UINT index;
        TRY(dx->GetSubresourceIndex(&index));
        D3D11_TEXTURE2D_DESC desc={};
        frame->GetDesc(&desc);
        if(desc.Format!=DXGI_FORMAT_NV12||desc.Width<width||desc.Height<height)return E_FAIL;
        if(!staging){
            desc.ArraySize=1;desc.MipLevels=1;desc.BindFlags=0;desc.MiscFlags=0;
            desc.Usage=D3D11_USAGE_STAGING;desc.CPUAccessFlags=D3D11_CPU_ACCESS_READ;
            TRY(gpu->CreateTexture2D(&desc,nullptr,&staging));
        }
        // Queue this copy before mapping the previous surface so decode and readback overlap.
        context->CopySubresourceRegion(staging.Get(),0,0,0,0,frame.Get(),index,nullptr);
        context->Flush();
        staging.Swap(previous);
        std::swap(previousHeight,desc.Height);
        if(!staging) return S_FALSE;
        D3D11_MAPPED_SUBRESOURCE map={};
        TRY(context->Map(staging.Get(),0,D3D11_MAP_READ,0,&map));
        BYTE* ptr=(BYTE*)map.pData;
        for(UINT32 y=0;y<height;y++)memcpy(output+y*width,ptr+y*map.RowPitch,width);
        for(UINT32 y=0;y<height/2;y++)memcpy(output+(y+height)*width,ptr+(y+desc.Height)*map.RowPitch,width);
        context->Unmap(staging.Get(),0);
        return S_OK;
    }
    HRESULT format(){
        for(DWORD i=0;;i++){
            ComPtr<IMFMediaType> t;
            TRY(mft->GetOutputAvailableType(0,i,&t));
            GUID type={};
            if(FAILED(t->GetGUID(MF_MT_SUBTYPE,&type)) || type!=MFVideoFormat_NV12)continue;
            UINT32 w,h;
            TRY(MFGetAttributeSize(t.Get(),MF_MT_FRAME_SIZE,&w,&h));
            if(w!=width || h<height || h>height+32)return MF_E_INVALIDMEDIATYPE;
            rows=h;
            pitch=MFGetAttributeUINT32(t.Get(),MF_MT_DEFAULT_STRIDE,w);
            if(pitch<width || pitch>width+1024)return MF_E_INVALIDMEDIATYPE;
            TRY(mft->SetOutputType(0,t.Get(),0));
            MFT_OUTPUT_STREAM_INFO info={};
            TRY(mft->GetOutputStreamInfo(0,&info));
            sample.Reset();buffer.Reset();staging.Reset();previous.Reset();previousHeight=0;
            provides=(info.dwFlags & MFT_OUTPUT_STREAM_PROVIDES_SAMPLES)!=0;
            if(provides)return S_OK;
            TRY(MFCreateSample(&sample));
            TRY(MFCreateMemoryBuffer(std::max<DWORD>(info.cbSize,pitch*rows*3/2),&buffer));
            TRY(sample->AddBuffer(buffer.Get()));
            return S_OK;
        }
    }
    HRESULT init(UINT32 w,UINT32 h,UINT32 fps,bool useGPU){
        width=w;height=h;duration=10000000/fps;tick=0;
        TRY(CoCreateInstance(__uuidof(CMSH264DecoderMFT),nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&mft)));
        if(useGPU){TRY(acceleration());}
        ComPtr<ICodecAPI> codec;
        if(SUCCEEDED(mft.As(&codec))){
            VARIANT flag={};flag.vt=VT_BOOL;flag.boolVal=VARIANT_TRUE;
            codec->SetValue(&CODECAPI_AVLowLatencyMode,&flag);
        }
        ComPtr<IMFAttributes> attrs;
        if(SUCCEEDED(mft->GetAttributes(&attrs)))attrs->SetUINT32(MF_LOW_LATENCY,TRUE);
        ComPtr<IMFMediaType> input;
        TRY(MFCreateMediaType(&input));
        TRY(input->SetGUID(MF_MT_MAJOR_TYPE,MFMediaType_Video));
        TRY(input->SetGUID(MF_MT_SUBTYPE,MFVideoFormat_H264));
        TRY(MFSetAttributeSize(input.Get(),MF_MT_FRAME_SIZE,w,h));
        TRY(MFSetAttributeRatio(input.Get(),MF_MT_FRAME_RATE,fps,1));
        TRY(input->SetUINT32(MF_MT_INTERLACE_MODE,MFVideoInterlace_Progressive));
        TRY(mft->SetInputType(0,input.Get(),0));
        TRY(format());
        TRY(mft->ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING,0));
        return mft->ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM,0);
    }
    HRESULT feed(BYTE* data,DWORD size,BYTE* nv12){
        ComPtr<IMFSample> in;
        ComPtr<IMFMediaBuffer> b;
        TRY(MFCreateSample(&in));
        TRY(MFCreateMemoryBuffer(size,&b));
        BYTE* ptr=nullptr;
        TRY(b->Lock(&ptr,nullptr,nullptr));memcpy(ptr,data,size);b->Unlock();
        TRY(b->SetCurrentLength(size));
        TRY(in->AddBuffer(b.Get()));
        in->SetSampleTime(tick);in->SetSampleDuration(duration);tick+=duration;
        TRY(mft->ProcessInput(0,in.Get(),0));
        bool decoded=false;
        for(int n=0;n<8;n++){
            DWORD flags=0;
            MFT_OUTPUT_DATA_BUFFER out={};out.pSample=sample.Get();
            if(buffer)buffer->SetCurrentLength(0);
            HRESULT result=mft->ProcessOutput(0,1,&out,&flags);
            ComPtr<IMFSample> delivered;
            if(provides && out.pSample)delivered.Attach(out.pSample);
            if(out.pEvents)out.pEvents->Release();
            if(result==MF_E_TRANSFORM_NEED_MORE_INPUT)return decoded?S_OK:S_FALSE;
            if(result==MF_E_TRANSFORM_STREAM_CHANGE){TRY(format());continue;}
            TRY(result);
            if(provides){
                if(!delivered)return E_FAIL;
                HRESULT copy=download(delivered.Get(),nv12);
                TRY(copy);if(copy==S_OK)decoded=true;continue;
            }
            DWORD len=0;
            TRY(buffer->Lock(&ptr,nullptr,&len));
            if(len<pitch*rows*3/2){buffer->Unlock();return E_FAIL;}
            for(UINT32 y=0;y<height;y++)memcpy(nv12+y*width,ptr+y*pitch,width);
            for(UINT32 y=0;y<height/2;y++)memcpy(nv12+(y+height)*width,ptr+(y+rows)*pitch,width);
            buffer->Unlock();decoded=true;
        }
        return decoded?S_OK:S_FALSE;
    }
};
extern "C" __declspec(dllexport) HRESULT OpenDecoder(int w,int h,int fps,int useGPU,Decoder** result){
    if(!result || w<1 || h<1 || fps<1)return E_INVALIDARG;
    TRY(CoInitializeEx(nullptr,COINIT_MULTITHREADED));
    HRESULT hr=MFStartup(MF_VERSION,MFSTARTUP_LITE);
    if(FAILED(hr)){CoUninitialize();return hr;}
    auto d=new Decoder();
    hr=d->init(w,h,fps,useGPU!=0);
    if(FAILED(hr)){delete d;MFShutdown();CoUninitialize();return hr;}
    *result=d;return S_OK;
}
extern "C" __declspec(dllexport) HRESULT Decode(Decoder* d,BYTE* data,int length,BYTE* dest){
    return d->feed(data+1,length-1,dest+1);
}
extern "C" __declspec(dllexport) void CloseDecoder(Decoder* d){
    delete d;MFShutdown();CoUninitialize();
}

