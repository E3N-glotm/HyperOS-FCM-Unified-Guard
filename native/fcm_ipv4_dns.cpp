#include "fcm_ipv4_dns.hpp"
#include <algorithm>
#include <cerrno>
#include <chrono>
#include <cstring>
#include <fcntl.h>
#include <poll.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <unistd.h>
#include <stdlib.h>

namespace fcmu::dns {
namespace {
constexpr size_t kMaxPacket=4096;
constexpr size_t kMaxRecords=96;
constexpr size_t kMaxAnswers=8;
uint16_t u16(const uint8_t* p) { return uint16_t(p[0])<<8 | p[1]; }
std::string canonical(std::string_view v) {
    std::string s(v);
    if (!s.empty() && s.back()=='.') s.pop_back();
    for (char& c:s) if(c>='A'&&c<='Z') c=char(c-'A'+'a');
    return s;
}
bool name(const uint8_t* b,size_t n,size_t& pos,std::string& out) {
    size_t at=pos, jumps=0, total=0;
    bool jumped=false;
    out.clear();
    while(at<n && total++<256) {
        const uint8_t len=b[at++];
        if((len&0xc0)==0xc0) {
            if(at>=n || ++jumps>16) return false;
            size_t next=(size_t(len&0x3f)<<8)|b[at++];
            // DNS compression refers to an earlier name. Reject loops and
            // forward pointers instead of parsing attacker-controlled cycles.
            if(next>=at-2 || next>=n) return false;
            if(!jumped) pos=at;
            jumped=true; at=next; continue;
        }
        if(len&0xc0 || len>63 || at+len>n) return false;
        if(len==0) { if(!jumped) pos=at; return !out.empty(); }
        if(!out.empty()) out.push_back('.');
        if(out.size()+len>253) return false;
        for(size_t i=0;i<len;i++){
            char c=char(b[at++]);
            if(c>='A'&&c<='Z') c=char(c-'A'+'a');
            if(!((c>='a'&&c<='z')||(c>='0'&&c<='9')||c=='-'||c=='_')) return false;
            out.push_back(c);
        }
    }
    return false;
}
struct Record { std::string owner, cname; IPv4 address{}; uint16_t type=0; };
struct Fd {
    int fd=-1;
    ~Fd(){ if(fd>=0) close(fd); }
};
}
bool allowed_host(std::string_view input) {
    const auto h=canonical(input);
    if(h=="mtalk.google.com") return true;
    // Google FCM documented alternate names: no wildcard suffix matching.
    for(char i='1';i<='8';++i)
        if(h==std::string("alt")+i+"-mtalk.google.com") return true;
    return false;
}
bool public_ipv4(const IPv4& a) {
    const unsigned x=a[0],y=a[1],z=a[2];
    return x!=0 && x!=10 && x!=127 && x<224 &&
      !(x==169&&y==254) && !(x==172&&y>=16&&y<=31) &&
      !(x==192&&y==168) && !(x==100&&y>=64&&y<=127) &&
      !(x==192&&y==0) && !(x==192&&y==88&&z==99) &&
      !(x==198&&(y==18||y==19)) && !(x==198&&y==51&&z==100) &&
      !(x==203&&y==0&&z==113);
}
std::vector<uint8_t> make_query(std::string_view input,uint16_t id) {
    if(!allowed_host(input)) return {};
    const auto host=canonical(input);
    std::vector<uint8_t> q={uint8_t(id>>8),uint8_t(id),1,0,0,1,0,0,0,0,0,0};
    size_t start=0;
    while(start<host.size()){
        auto end=host.find('.',start);
        if(end==std::string::npos) end=host.size();
        auto len=end-start;
        if(!len||len>63) return {};
        q.push_back(uint8_t(len));
        q.insert(q.end(),host.begin()+start,host.begin()+end);
        start=end+1;
    }
    q.insert(q.end(),{0,0,1,0,1}); // QTYPE=A; QCLASS=IN
    return q;
}
std::vector<IPv4> parse_answer(const uint8_t* b,size_t n,std::string_view input,uint16_t id) {
    if(!b || n<12 || n>kMaxPacket || !allowed_host(input) || u16(b)!=id) return {};
    const uint16_t flags=u16(b+2), qd=u16(b+4), an=u16(b+6);
    if(!(flags&0x8000) || (flags&0x7800) || (flags&0x0200) ||
       (flags&0x000f) || qd!=1 || an==0 || an>kMaxRecords) return {};
    size_t pos=12;
    std::string q;
    if(!name(b,n,pos,q)||q!=canonical(input)||pos+4>n||
       u16(b+pos)!=1||u16(b+pos+2)!=1) return {};
    pos+=4;
    std::vector<Record> records;
    for(unsigned i=0;i<an;++i){
        Record r;
        if(!name(b,n,pos,r.owner)||pos+10>n) return {};
        r.type=u16(b+pos);
        auto cls=u16(b+pos+2),len=u16(b+pos+8);
        pos+=10;
        if(pos+len>n) return {};
        if(cls==1 && r.type==1 && len==4){
            std::copy_n(b+pos,4,r.address.begin());
            if(public_ipv4(r.address)) records.push_back(r);
        } else if(cls==1 && r.type==5){
            size_t cp=pos;
            if(!name(b,n,cp,r.cname)||cp!=pos+len) return {};
            records.push_back(r);
        }
        pos+=len;
    }
    // Accept only A records on the queried owner's answer chain; ignore
    // unrelated answer records and the additional section entirely.
    std::string owner=canonical(input);
    std::vector<std::string> seen;
    for(unsigned hop=0;hop<9;++hop){
        if(std::find(seen.begin(),seen.end(),owner)!=seen.end()) return {};
        seen.push_back(owner);
        std::vector<IPv4> out;
        std::string next;
        for(const auto& r:records){
            if(r.owner!=owner) continue;
            if(r.type==5){
                if(!next.empty()&&next!=r.cname) return {};
                next=r.cname;
            } else if(r.type==1 && out.size()<kMaxAnswers &&
                      std::find(out.begin(),out.end(),r.address)==out.end()) out.push_back(r.address);
        }
        if(!next.empty()&&!out.empty()) return {};
        if(!out.empty()) return out;
        if(next.empty()) return {};
        owner=next;
    }
    return {};
}
std::vector<IPv4> query(std::string_view host,const std::vector<IPv4>& servers,
                        uint64_t network,BindSocket bind) {
    if(!allowed_host(host)||!network||!bind) return {};
    using namespace std::chrono;
    const auto deadline=steady_clock::now()+milliseconds(2200);
    unsigned tried=0;
    for(const auto& server:servers){
        if(++tried>2||steady_clock::now()>=deadline) break;
        // Local routers / carrier DNS may legitimately use private IPv4.
        if(server[0]==0||server[0]==127||server[0]>=224) continue;
        const uint16_t id=uint16_t(arc4random_uniform(65536));
        const auto q=make_query(host,id);
        if(q.empty()) return {};
        Fd s{socket(AF_INET,SOCK_DGRAM|SOCK_CLOEXEC|SOCK_NONBLOCK,IPPROTO_UDP)};
        if(s.fd<0||bind(network,s.fd)!=0) continue;
        sockaddr_in dst{};
        dst.sin_family=AF_INET;dst.sin_port=htons(53);
        std::memcpy(&dst.sin_addr,server.data(),4);
        if(connect(s.fd,reinterpret_cast<sockaddr*>(&dst),sizeof dst)!=0) continue;
        if(send(s.fd,q.data(),q.size(),0)!=static_cast<ssize_t>(q.size())) continue;
        auto end=std::min(deadline,steady_clock::now()+milliseconds(1100));
        while(steady_clock::now()<end){
            auto left=duration_cast<milliseconds>(end-steady_clock::now()).count();
            if(left<=0) break;
            pollfd p{s.fd,POLLIN,0};
            int rc=poll(&p,1,int(left));
            if(rc<0&&errno==EINTR) continue;
            if(rc<=0||!(p.revents&POLLIN)) break;
            uint8_t answer[kMaxPacket];
            ssize_t got=recv(s.fd,answer,sizeof answer,MSG_TRUNC);
            if(got<12||got>ssize_t(sizeof answer)) continue;
            auto addresses=parse_answer(answer,size_t(got),host,id);
            if(!addresses.empty()) return addresses;
        }
    }
    return {};
}
}
