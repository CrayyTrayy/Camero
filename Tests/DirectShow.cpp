#include <initializer_list>
#include <windows.h>
#include <dshow.h>
#include <cstdio>
#include <wrl/client.h>
using Microsoft::WRL::ComPtr;
#define CHECK(t) if(!(t)){printf("Failed at %d\n",__LINE__);return 1;}
int main(){
    CoInitializeEx(nullptr,COINIT_MULTITHREADED);
    HMODULE module=LoadLibraryW(L".\\CameroCamera.dll");
    CHECK(module);
    auto create=(void*(*)(int,int,float))GetProcAddress(module,"scCreateCamera");
    auto destroy=(void(*)(void*))GetProcAddress(module,"scDeleteCamera");
    auto factory=(HRESULT(WINAPI*)(REFCLSID,REFIID,LPVOID*))GetProcAddress(module,"DllGetClassObject");
    CHECK(create && destroy && factory);
    CLSID clsid;
    CHECK(SUCCEEDED(CLSIDFromString(L"{98BA7231-5FA5-4647-9571-358EB472BC9E}",&clsid)));
    auto nv=(void*(*)(int,int,float))GetProcAddress(module,"scCreateNV12");
    CHECK(nv);
    {
        ComPtr<IClassFactory> cf; CHECK(SUCCEEDED(factory(clsid,IID_PPV_ARGS(&cf))));
        ComPtr<IBaseFilter> filter; CHECK(SUCCEEDED(cf->CreateInstance(nullptr,IID_PPV_ARGS(&filter))));
        ComPtr<IEnumPins> pins; CHECK(SUCCEEDED(filter->EnumPins(&pins)));
        ComPtr<IPin> pin; CHECK(pins->Next(1,pin.GetAddressOf(),nullptr)==S_OK);
        ComPtr<IAMStreamConfig> fmt; CHECK(SUCCEEDED(pin.As(&fmt)));
        int count=0,bytes=0; CHECK(SUCCEEDED(fmt->GetNumberOfCapabilities(&count,&bytes)));
        CHECK(count>0 && bytes==sizeof(VIDEO_STREAM_CONFIG_CAPS));
        VIDEO_STREAM_CONFIG_CAPS caps{};
        AM_MEDIA_TYPE* mt=nullptr; CHECK(fmt->GetStreamCaps(0,&mt,(BYTE*)&caps)==S_OK && mt);
        CHECK(mt->subtype==MEDIASUBTYPE_NV12 && caps.InputSize.cx==1920 && caps.InputSize.cy==1080);
        CoTaskMemFree(mt->pbFormat); CoTaskMemFree(mt);
        printf("Offline capture enumeration passed\\n");
    }
    for(bool fast:{false,true})for(int height:{1080,720,2160})for(int fps:{30,60}){
        int width=height*16/9;
        auto h=(fast?nv:create)(width,height,(float)fps);CHECK(h);
        {
            ComPtr<IClassFactory> cf;CHECK(SUCCEEDED(factory(clsid,IID_PPV_ARGS(&cf))));
            ComPtr<IBaseFilter> filter;CHECK(SUCCEEDED(cf->CreateInstance(nullptr,IID_PPV_ARGS(&filter))));
            ComPtr<IAMStreamConfig> fmt;CHECK(SUCCEEDED(filter.As(&fmt)));
            AM_MEDIA_TYPE* mt=nullptr;CHECK(SUCCEEDED(fmt->GetFormat(&mt)));
            auto vi=(VIDEOINFOHEADER*)mt->pbFormat;
            CHECK(mt->subtype==(fast?MEDIASUBTYPE_NV12:MEDIASUBTYPE_RGB24));
            CHECK(vi->bmiHeader.biSizeImage==width*height*3/(fast?2:1));
            printf("%s ",fast?"NV12":"RGB24");
            printf("DirectShow %ld x %ld, %.3f fps\n",vi->bmiHeader.biWidth,vi->bmiHeader.biHeight,1e7/vi->AvgTimePerFrame);
            CHECK(vi->bmiHeader.biWidth==width && vi->bmiHeader.biHeight==height && vi->AvgTimePerFrame==(10000000+fps/2)/fps);
            CoTaskMemFree(mt->pbFormat);CoTaskMemFree(mt);
        }
        destroy(h);
    }
    CoUninitialize();
}

