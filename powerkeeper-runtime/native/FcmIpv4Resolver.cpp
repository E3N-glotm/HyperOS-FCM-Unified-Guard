#include "FcmIpv4Resolver.hpp"
#include "../../native/fcm_ipv4_dns.hpp"
#include <android/multinetwork.h>
#include <android/log.h>
#include <sys/socket.h>
#include <netdb.h>
#include <algorithm>
#include <cstdint>
#include <string>
#include <vector>

namespace fcmu::gms {
Original original_getaddrinfo=nullptr;
namespace {
bool failed(JNIEnv* e) { if(!e->ExceptionCheck()) return false; e->ExceptionClear(); return true; }
struct Frame {
    JNIEnv* e; bool ok;
    explicit Frame(JNIEnv* x):e(x),ok(x->PushLocalFrame(96)==JNI_OK){}
    ~Frame(){ if(ok) e->PopLocalFrame(nullptr); }
    jobjectArray finish(jobjectArray a){
        if(!ok) return nullptr;
        ok=false;
        return static_cast<jobjectArray>(e->PopLocalFrame(a));
    }
};
jmethodID method(JNIEnv* e,jclass c,const char* name,const char* sig){
    if(!c) return nullptr;
    auto id=e->GetMethodID(c,name,sig);
    if(failed(e)) return nullptr;
    return id;
}
jobject call(JNIEnv* e,jobject o,const char* n,const char* sig){
    if(!o) return nullptr;
    auto c=e->GetObjectClass(o);
    auto m=method(e,c,n,sig);
    if(!m) return nullptr;
    auto r=e->CallObjectMethod(o,m);
    return failed(e)?nullptr:r;
}
struct Network {
    uint64_t handle=0;
    std::vector<dns::IPv4> servers;
};
Network current(JNIEnv* e,jint net_id,const char** reason) {
    *reason="network-api";
    Network out;
    // No policy bypass: explicitly bound non-default networks, VPNs and
    // active Private DNS are delegated to Android's original resolver.
    jclass at=e->FindClass("android/app/ActivityThread");
    if(failed(e)||!at) return {};
    auto cur=e->GetStaticMethodID(at,"currentApplication","()Landroid/app/Application;");
    if(failed(e)||!cur) return {};
    auto app=e->CallStaticObjectMethod(at,cur);
    if(failed(e)||!app) return {};
    auto ac=e->GetObjectClass(app);
    auto get=method(e,ac,"getSystemService","(Ljava/lang/String;)Ljava/lang/Object;");
    if(!get) return {};
    auto key=e->NewStringUTF("connectivity");
    if(failed(e)||!key) return {};
    auto cm=e->CallObjectMethod(app,get,key);
    if(failed(e)||!cm) return {};
    auto network=call(e,cm,"getActiveNetwork","()Landroid/net/Network;");
    if(!network){*reason="no-active-network";return {};}
    auto nc=e->GetObjectClass(network);
    auto hm=method(e,nc,"getNetworkHandle","()J");
    if(!hm) return {};
    auto handle=uint64_t(e->CallLongMethod(network,hm));
    if(failed(e)||!handle) return {};
    const uint32_t active_id=uint32_t(handle>>32);
    if(!active_id || (net_id!=0&&uint32_t(net_id)!=active_id)){*reason="explicit-network-mismatch";return {};}
    // The Java API is available from API 23; avoid a new mandatory
    // android_getprocnetwork symbol (NDK API 31) in the production PK .so.
    auto cm_cls=e->GetObjectClass(cm);
    auto bound_m=method(e,cm_cls,"getBoundNetworkForProcess","()Landroid/net/Network;");
    if(!bound_m) return {};
    auto bound=e->CallObjectMethod(cm,bound_m);
    if(failed(e)) return {};
    if(bound){
        auto bh=uint64_t(e->CallLongMethod(bound,hm));
        if(failed(e)||bh!=handle){*reason="bound-network-mismatch";return {};}
    }
    auto cc=e->GetObjectClass(cm);
    auto caps_method=method(e,cc,"getNetworkCapabilities","(Landroid/net/Network;)Landroid/net/NetworkCapabilities;");
    auto lp_method=method(e,cc,"getLinkProperties","(Landroid/net/Network;)Landroid/net/LinkProperties;");
    if(!caps_method||!lp_method) return {};
    auto caps=e->CallObjectMethod(cm,caps_method,network);
    if(failed(e)||!caps) return {};
    auto cp=e->GetObjectClass(caps);
    auto has_cap=method(e,cp,"hasCapability","(I)Z");
    auto has_transport=method(e,cp,"hasTransport","(I)Z");
    if(!has_cap||!has_transport) return {};
    bool internet=e->CallBooleanMethod(caps,has_cap,12);
    if(failed(e)||!internet) return {};
    bool not_vpn=e->CallBooleanMethod(caps,has_cap,15);
    if(failed(e)||!not_vpn){*reason="vpn-or-policy";return {};}
    bool wifi=e->CallBooleanMethod(caps,has_transport,1);
    if(failed(e)) return {};
    bool cell=e->CallBooleanMethod(caps,has_transport,0);
    if(failed(e)||(!wifi&&!cell)) return {};
    auto lp=e->CallObjectMethod(cm,lp_method,network);
    if(failed(e)||!lp) return {};
    auto lc=e->GetObjectClass(lp);
    auto private_dns=method(e,lc,"isPrivateDnsActive","()Z");
    // API 28+ only: no assumption about hidden/absent policy APIs.
    if(!private_dns) return {};
    bool active=e->CallBooleanMethod(lp,private_dns);
    if(failed(e)||active){*reason="private-dns-active";return {};}
    auto private_name_method=method(e,lc,"getPrivateDnsServerName","()Ljava/lang/String;");
    if(!private_name_method) return {};
    auto private_name=e->CallObjectMethod(lp,private_name_method);
    if(failed(e)||private_name){*reason="private-dns-configured";return {};}
    auto list=call(e,lp,"getDnsServers","()Ljava/util/List;");
    if(!list) return {};
    auto lclass=e->GetObjectClass(list);
    auto size_m=method(e,lclass,"size","()I");
    auto get_m=method(e,lclass,"get","(I)Ljava/lang/Object;");
    if(!size_m||!get_m) return {};
    auto count=e->CallIntMethod(list,size_m);
    if(failed(e)||count<0||count>32) return {};
    for(jint i=0;i<count&&out.servers.size()<2;++i){
        auto a=e->CallObjectMethod(list,get_m,i);
        if(failed(e)||!a) return {};
        auto bytes=static_cast<jbyteArray>(call(e,a,"getAddress","()[B"));
        if(bytes&&e->GetArrayLength(bytes)==4){
            dns::IPv4 ip{};
            e->GetByteArrayRegion(bytes,0,4,reinterpret_cast<jbyte*>(ip.data()));
            if(failed(e)) return {};
            if(std::find(out.servers.begin(),out.servers.end(),ip)==out.servers.end()) out.servers.push_back(ip);
        }
        if(bytes)e->DeleteLocalRef(bytes);
        e->DeleteLocalRef(a);
    }
    if(out.servers.empty()){*reason="no-ipv4-dns";return {};}
    // Confirm the default hasn't changed since collecting LinkProperties.
    auto again=call(e,cm,"getActiveNetwork","()Landroid/net/Network;");
    if(!again) return {};
    auto h2=uint64_t(e->CallLongMethod(again,hm));
    if(failed(e)||h2!=handle){*reason="network-changed";return {};}
    *reason="network-ok";
    out.handle=handle;
    return out;
}
bool compatible_hints(JNIEnv* e,jobject h) {
    if(!h) return false;
    auto cls=e->GetObjectClass(h);
    if(failed(e)||!cls) return false;
    auto family=e->GetFieldID(cls,"ai_family","I");
    if(failed(e)||!family) return false;
    auto flags=e->GetFieldID(cls,"ai_flags","I");
    if(failed(e)||!flags) return false;
    jint f=e->GetIntField(h,family),fl=e->GetIntField(h,flags);
    return !failed(e)&&(f==AF_INET||f==AF_UNSPEC)&&!(fl&AI_NUMERICHOST);
}
}
jobjectArray resolve(JNIEnv* e,jobject self,jstring node,jobject hints,jint net_id) {
    // The hook is installed only in GMS. Even there, all non-FCM lookups
    // and unsupported policy/network cases keep exact original behavior.
    auto invoke_original=[&](){ return original_getaddrinfo?original_getaddrinfo(e,self,node,hints,net_id):nullptr; };
    static thread_local bool in_resolver=false;
    if(!node||e->ExceptionCheck()||in_resolver) return invoke_original();
    struct RecursionGuard { bool& flag; explicit RecursionGuard(bool& f):flag(f){flag=true;} ~RecursionGuard(){flag=false;} } recursion(in_resolver);
    Frame frame(e);
    if(!frame.ok){failed(e);return invoke_original();}
    auto original=[&](){ frame.finish(nullptr); return invoke_original(); };
    auto chars=e->GetStringUTFChars(node,nullptr);
    if(failed(e)||!chars) return original();
    std::string host(chars);
    e->ReleaseStringUTFChars(node,chars);
    if(!dns::allowed_host(host)) return original();
    // Every selected FCM lookup has an explicit terminal diagnostic.
    // The existing root event worker persists only these allowlisted logs.
    auto fallback=[&](const char* reason,uint64_t net){
        __android_log_print(ANDROID_LOG_INFO,"FCMU-DNS","FCMU39 lookup fallback host=%s netid=%u reason=%s",
                            host.c_str(),uint32_t(net>>32),reason);
        return original();
    };
    if(!compatible_hints(e,hints)) return fallback("unsupported-hints",0);
    const char* reason="unknown";
    const auto net=current(e,net_id,&reason);
    if(!net.handle) return fallback(reason,0);
    const auto result=dns::query(host,net.servers,net.handle,android_setsocknetwork,&reason);
    if(result.empty()) return fallback(reason,net.handle);
    const char* transport=reason;
    const auto after=current(e,net_id,&reason);
    if(after.handle!=net.handle||after.servers!=net.servers) return fallback("network-changed",net.handle);
    auto cls=e->FindClass("java/net/InetAddress");
    if(failed(e)||!cls) return fallback("inetaddress-construction",net.handle);
    auto create=e->GetStaticMethodID(cls,"getByAddress","(Ljava/lang/String;[B)Ljava/net/InetAddress;");
    if(failed(e)||!create) return fallback("inetaddress-construction",net.handle);
    auto array=e->NewObjectArray(jsize(result.size()),cls,nullptr);
    if(failed(e)||!array) return fallback("inetaddress-construction",net.handle);
    for(size_t i=0;i<result.size();++i){
        auto bytes=e->NewByteArray(4);
        if(failed(e)||!bytes) return fallback("inetaddress-construction",net.handle);
        e->SetByteArrayRegion(bytes,0,4,reinterpret_cast<const jbyte*>(result[i].data()));
        if(failed(e)) return fallback("inetaddress-construction",net.handle);
        auto addr=e->CallStaticObjectMethod(cls,create,node,bytes);
        if(failed(e)||!addr) return fallback("inetaddress-construction",net.handle);
        e->SetObjectArrayElement(array,jsize(i),addr);
        if(failed(e)) return fallback("inetaddress-construction",net.handle);
        e->DeleteLocalRef(bytes); e->DeleteLocalRef(addr);
    }
    // Log only the actual returned FCM address (not arbitrary app traffic).
    const auto ip=result.front();
    __android_log_print(ANDROID_LOG_INFO,"FCMU-DNS","FCMU39 lookup ok host=%s netid=%u reason=%s ip=%u.%u.%u.%u count=%zu",
                        host.c_str(),uint32_t(net.handle>>32),transport,ip[0],ip[1],ip[2],ip[3],result.size());
    return frame.finish(array);
}
}
