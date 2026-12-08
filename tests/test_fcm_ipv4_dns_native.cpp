#include "../native/fcm_ipv4_dns.hpp"
#include <cassert>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
#include <random>
#include <algorithm>
using namespace fcmu::dns;
using Bytes=std::vector<uint8_t>;
static void label(Bytes& b,const std::string& s){
    size_t p=0;
    while(p<s.size()){
        auto q=s.find('.',p);
        if(q==std::string::npos) q=s.size();
        b.push_back(uint8_t(q-p));
        b.insert(b.end(),s.begin()+p,s.begin()+q);
        p=q+1;
    }
    b.push_back(0);
}
static Bytes resp(std::string h="mtalk.google.com",uint16_t id=0x1234) {
    auto b=make_query(h,id);
    b[2]=0x81;b[3]=0x80;return b;
}
static void rr(Bytes& b,const std::string& owner,uint16_t type,const Bytes& value) {
    ++b[7];
    if(owner=="@") b.insert(b.end(),{0xc0,0x0c}); else label(b,owner);
    b.insert(b.end(),{uint8_t(type>>8),uint8_t(type),0,1,0,0,0,60,
                      uint8_t(value.size()>>8),uint8_t(value.size())});
    b.insert(b.end(),value.begin(),value.end());
}
static std::vector<IPv4> parse(const Bytes& b,const char* h="mtalk.google.com",uint16_t id=0x1234) {
    return parse_answer(b.data(),b.size(),h,id);
}
int main(){
    assert(allowed_host("mtalk.google.com"));
    assert(allowed_host("MTALK.GOOGLE.COM."));
    for(char i='1';i<='8';++i) assert(allowed_host(std::string("alt")+i+"-mtalk.google.com"));
    for(auto s:{"alt0-mtalk.google.com","alt9-mtalk.google.com","mtalk.google.com.evil.example","foo.mtalk.google.com","google.com","gmail.com","mtalk.google.com.."}) {
        assert(!allowed_host(s));assert(make_query(s,5).empty());
    }
    auto q=make_query("alt8-mtalk.google.com",0x1234);
    assert(q.size()>16&&q[0]==0x12&&q[1]==0x34&&q[5]==1);
    assert(q[q.size()-4]==0&&q[q.size()-3]==1&&q[q.size()-2]==0&&q.back()==1);
    auto b=resp();
    rr(b,"@",1,{142,250,99,188});
    assert(parse(b)==std::vector<IPv4>({IPv4{142,250,99,188}}));
    assert(parse(b,"mtalk.google.com",0x9999).empty());
    assert(parse(b,"alt1-mtalk.google.com").empty());
    // Mixed replies: unrelated A, AAAA and duplicates never escape chain.
    auto c=resp();Bytes cname;label(cname,"mobile-gtalk.l.google.com");
    rr(c,"@",5,cname);
    rr(c,"unrelated.example",1,{8,8,8,8});
    rr(c,"mobile-gtalk.l.google.com",28,Bytes(16,0x11));
    rr(c,"mobile-gtalk.l.google.com",1,{142,250,99,188});
    rr(c,"mobile-gtalk.l.google.com",1,{142,250,99,188});
    rr(c,"mobile-gtalk.l.google.com",1,{108,177,98,188});
    assert(parse(c)==std::vector<IPv4>({IPv4{142,250,99,188},IPv4{108,177,98,188}}));
    auto a=resp(); rr(a,"@",28,Bytes(16,0x11));assert(parse(a).empty());
    for(auto ip:std::vector<Bytes>{{127,0,0,1},{10,1,1,1},{192,168,1,1},{192,0,2,1},{203,0,113,1},{198,51,100,1},{224,1,1,1},{0,0,0,0}}){
        auto d=resp();rr(d,"@",1,ip);assert(parse(d).empty());
    }
    auto tc=b;tc[2]|=2;assert(parse(tc).empty());
    auto nx=b;nx[3]=0x83;assert(parse(nx).empty());
    auto wrong=b;wrong[wrong.size()-4]=0;assert(parse(wrong).empty());
    auto loop=resp();rr(loop,"@",5,{0xc0,0x0c});assert(parse(loop).empty());
    auto conflict=b;rr(conflict,"@",5,cname);assert(parse(conflict).empty());
    auto additional=resp();rr(additional,"unrelated.example",1,{8,8,8,8});assert(parse(additional).empty());
    for(size_t n=0;n<b.size();++n) assert(parse_answer(b.data(),n,"mtalk.google.com",0x1234).empty());
    // Fixed-seed mutation smoke test: parser must not crash, loop, or
    // return private/invalid addresses on untrusted datagrams.
    std::mt19937 rng(20261204);
    for(unsigned i=0;i<50000;++i){
        auto m=c;
        for(unsigned j=0;j<1+rng()%7;++j) m[rng()%m.size()]=uint8_t(rng());
        for(auto x:parse(m)) assert(public_ipv4(x));
    }
    const char* reason=nullptr;
    auto deny=[](uint64_t,int){return -1;};
    assert(query("mtalk.google.com",{{192,0,2,53}},1,deny,&reason).empty());
    assert(std::string(reason)=="udp-dns-bind");
    assert(query("example.com",{{192,0,2,53}},1,deny,&reason).empty());
    assert(std::string(reason)=="invalid-query");
    puts("PASS: exact host allowlist, A-only request, compression, CNAME, public IPv4, malformed/truncated/mismatched replies, 50000 mutations");
    return 0;
}
