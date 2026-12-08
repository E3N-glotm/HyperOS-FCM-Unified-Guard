#include "../native/fcm_ipv4_dns.hpp"
#include <cassert>
#include <cstdio>
#include <string>
using namespace fcmu::dns;
int main(){
    const char* reason=nullptr;
    auto bind=[](uint64_t,int){return 0;}; // CI-only isolated namespace.
    auto a=query("mtalk.google.com",{{192,0,2,53}},1,bind,&reason);
    assert(a.size()==1 && a.front()==(IPv4{142,250,99,188}));
    assert(std::string(reason)=="tcp-dns-ok");
    puts("PASS UDP TC -> current-server TCP DNS, framed A response");
}
