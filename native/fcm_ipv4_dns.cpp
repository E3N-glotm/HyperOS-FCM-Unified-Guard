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
namespace {
using Clock=std::chrono::steady_clock;
using Deadline=Clock::time_point;
int wait_fd(int fd,short events,Deadline end){
    while(Clock::now()<end){
        auto ms=std::chrono::duration_cast<std::chrono::milliseconds>(end-Clock::now()).count();
        if(ms<=0) return 0;
        pollfd p{fd,events,0};
        int rc=poll(&p,1,int(ms));
        if(rc<0&&errno==EINTR) continue;
        if(rc<=0) return rc;
        return (p.revents&events)?1:-1;
    }
    return 0;
}
bool transfer(int fd,uint8_t* data,size_t n,bool writing,Deadline end){
    while(n){
        if(wait_fd(fd,writing?POLLOUT:POLLIN,end)!=1) return false;
        ssize_t got=writing?send(fd,data,n,MSG_NOSIGNAL):recv(fd,data,n,0);
        if(got<0&&(errno==EINTR||errno==EAGAIN||errno==EWOULDBLOCK)) continue;
        if(got<=0) return false;
        data+=got;n-=size_t(got);
    }
    return true;
}
std::vector<IPv4> tcp_query(const sockaddr_in& dst,const std::vector<uint8_t>& q,
                           std::string_view host,uint16_t id,uint64_t net,
                           BindSocket bind,Deadline end,const char*& why){
    Fd s{socket(AF_INET,SOCK_STREAM|SOCK_CLOEXEC|SOCK_NONBLOCK,IPPROTO_TCP)};
    if(s.fd<0){why="tcp-dns-socket";return {};}
    if(bind(net,s.fd)!=0){why="tcp-dns-bind";return {};}
    int rc=connect(s.fd,reinterpret_cast<const sockaddr*>(&dst),sizeof dst);
    if(rc!=0){
        if(errno!=EINPROGRESS||wait_fd(s.fd,POLLOUT,end)!=1){why="tcp-dns-connect";return {};}
        int error=0;socklen_t n=sizeof error;
        if(getsockopt(s.fd,SOL_SOCKET,SO_ERROR,&error,&n)!=0||error){why="tcp-dns-connect";return {};}
    }
    std::vector<uint8_t> frame={uint8_t(q.size()>>8),uint8_t(q.size())};
    frame.insert(frame.end(),q.begin(),q.end());
    uint8_t len[2]{};
    if(!transfer(s.fd,frame.data(),frame.size(),true,end)||!transfer(s.fd,len,2,false,end)){
        why="tcp-dns-io";return {};
    }
    size_t size=u16(len);
    if(size<12||size>kMaxPacket){why="tcp-dns-length";return {};}
    std::vector<uint8_t> answer(size);
    if(!transfer(s.fd,answer.data(),size,false,end)){why="tcp-dns-io";return {};}
    auto result=parse_answer(answer.data(),answer.size(),host,id);
    why=result.empty()?"tcp-dns-invalid-answer":"tcp-dns-ok";
    return result;
}
}
std::vector<IPv4> query(std::string_view host,const std::vector<IPv4>& servers,
                        uint64_t network,BindSocket bind,const char** reason) {
    const char* why="invalid-query";
    if(reason)*reason=why;
    if(!allowed_host(host)||!network||!bind) return {};
    using namespace std::chrono;
    // At most two current-network servers, UDP then TCP, one shared budget.
    const auto deadline=Clock::now()+milliseconds(3600);
    unsigned tried=0;
    for(const auto& server:servers){
        if(++tried>2||Clock::now()>=deadline) break;
        if(server[0]==0||server[0]==127||server[0]>=224) continue;
        const uint16_t id=uint16_t(arc4random_uniform(65536));
        const auto q=make_query(host,id);
        if(q.empty()) return {};
        sockaddr_in dst{};
        dst.sin_family=AF_INET;dst.sin_port=htons(53);
        std::memcpy(&dst.sin_addr,server.data(),4);
        Fd s{socket(AF_INET,SOCK_DGRAM|SOCK_CLOEXEC|SOCK_NONBLOCK,IPPROTO_UDP)};
        if(s.fd<0){why="udp-dns-socket";continue;}
        if(bind(network,s.fd)!=0){why="udp-dns-bind";continue;}
        if(connect(s.fd,reinterpret_cast<sockaddr*>(&dst),sizeof dst)!=0){why="udp-dns-connect";continue;}
        if(send(s.fd,q.data(),q.size(),0)!=static_cast<ssize_t>(q.size())){why="udp-dns-send";continue;}
        auto end=std::min(deadline,Clock::now()+milliseconds(850));
        why="udp-dns-timeout";
        while(Clock::now()<end){
            if(wait_fd(s.fd,POLLIN,end)!=1) break;
            uint8_t answer[kMaxPacket];
            ssize_t got=recv(s.fd,answer,sizeof answer,MSG_TRUNC);
            if(got<12||got>ssize_t(sizeof answer)){why="udp-dns-length";continue;}
            auto addresses=parse_answer(answer,size_t(got),host,id);
            if(!addresses.empty()){if(reason)*reason="udp-dns-ok";return addresses;}
            why="udp-dns-invalid-answer";
            if(u16(answer)==id&&(u16(answer+2)&0x8200)==0x8200) break;
        }
        auto addresses=tcp_query(dst,q,host,id,network,bind,
                  std::min(deadline,Clock::now()+milliseconds(950)),why);
        if(!addresses.empty()){if(reason)*reason=why;return addresses;}
    }
    if(reason)*reason=why;
    return {};
}
}
