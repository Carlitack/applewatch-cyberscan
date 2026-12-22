#include "CResolver.h"
#include <string.h>

#ifdef __APPLE__
#include <TargetConditionals.h>
#include <arpa/inet.h>
#include <netdb.h>
#include <netinet/in.h>
#include <resolv.h>

int cw_dns_servers(char *buffer, size_t capacity) {
    if (!buffer || capacity == 0) return -1;
    buffer[0] = '\0';
    struct __res_state state;
    memset(&state, 0, sizeof(state));
    if (res_ninit(&state) != 0) return -1;
    union res_sockaddr_union servers[NI_MAXSERV];
    int count = res_getservers(&state, servers, NI_MAXSERV);
    int written = 0;
    for (int i = 0; i < count; i++) {
        char host[NI_MAXHOST];
        const struct sockaddr *sa = (const struct sockaddr *)&servers[i];
        socklen_t len = sa->sa_family == AF_INET6 ? sizeof(struct sockaddr_in6) : sizeof(struct sockaddr_in);
        if (sa->sa_family != AF_INET && sa->sa_family != AF_INET6) continue;
        if (getnameinfo(sa, len, host, sizeof(host), NULL, 0, NI_NUMERICHOST) != 0) continue;
        if (strlen(buffer) + strlen(host) + 2 > capacity) break;
        if (written) strlcat(buffer, "\n", capacity);
        strlcat(buffer, host, capacity);
        written++;
    }
    res_ndestroy(&state);
    return written;
}
#else
int cw_dns_servers(char *buffer, size_t capacity) {
    if (buffer && capacity) buffer[0] = '\0';
    return -1;
}
#endif
