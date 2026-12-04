#include "../native/fcm_ipv4_dns.hpp"
#include <android/multinetwork.h>
#include <arpa/inet.h>
#include <cstdio>
#include <cstdlib>
#include <cerrno>
#include <cstring>
using namespace fcmu::dns;
int main(int argc,char**argv) {
    if(argc<4||argc>5||!allowed_host(argv[2])) return 2;
    char* end=nullptr;
    unsigned long netid=strtoul(argv[1],&end,10);
    if(!end||*end||!netid||netid>65535) return 2;
    uint64_t handle=(uint64_t(netid)<<32)|0xcafed00dULL;
    std::vector<IPv4> dns;
    for(int i=3;i<argc;i++){
        IPv4 addr{};
        if(inet_pton(AF_INET,argv[i],addr.data())!=1) return 2;
        dns.push_back(addr);
    }
    auto result=query(argv[2],dns,handle,android_setsocknetwork);
    if(result.empty()){puts("NO_VERIFIED_A_ANSWER");return 1;}
    for(auto ip:result) printf("A %u.%u.%u.%u\n",ip[0],ip[1],ip[2],ip[3]);
    return 0;
}
