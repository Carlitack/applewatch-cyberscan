#ifndef CRESOLVER_H
#define CRESOLVER_H
#include <stddef.h>
/// Écrit les serveurs DNS du système, séparés par '\n'. Renvoie leur nombre, ou -1.
int cw_dns_servers(char *buffer, size_t capacity);
#endif
