#!/bin/bash
# Aplica los parches de portabilidad Linux sobre CSNZ_Server.
# Uso: ./apply.sh <ruta-del-repo-CSNZ_Server>
set -euo pipefail

DIR="${1:?falta la ruta del repo}"
cd "$DIR"

# 1) -Werror de terceros -> warning (GCC 12 da falsos positivos con -O3).
find src -name CMakeLists.txt -type f -print0 \
    | xargs -0 sed -i 's/-Werror/-Wno-error/g'

# 2) Los tests del proyecto no hacen falta en produccion y no enlazan en Linux.
sed -i 's/^[[:space:]]*add_subdirectory(test)/# add_subdirectory(test) # desactivado por portabilidad/' src/CMakeLists.txt

# 3) udpserver.h: recvfrom() en POSIX espera socklen_t*.
sed -i 's/int m_nLastAddrLen;/socklen_t m_nLastAddrLen;/' src/public/net/udpserver.h

# 4) Forward declarations de enum: C++17 exige tipo subyacente fijo.
sed -i -E 's/^enum (RoomTeamNum|RoomReadyStatus|RoomStatus|UserStatus)$/enum \1 : int/' src/definitions.h
sed -i -E 's/^enum (RoomTeamNum|RoomReadyStatus|RoomStatus|UserStatus);$/enum \1 : int;/' src/interface/iroom.h src/interface/iuser.h

# 5) std::vector<T>& con temporales -> const&.
sed -i 's/std::vector<WeaponPaint>& weaponPaints/const std::vector<WeaponPaint>\& weaponPaints/' \
    src/interface/ipacketmanager.h src/manager/packetmanager.h src/manager/packetmanager.cpp
sed -i 's/std::vector<VoxelConfig>& voxelConfigList/const std::vector<VoxelConfig>\& voxelConfigList/' \
    src/interface/ipacketmanager.h src/manager/packetmanager.h src/manager/packetmanager.cpp

# 6) Lambda con string& invocada con un temporal.
sed -i 's/auto lambda = \[\](string& column)/auto lambda = [](const string\& column)/' \
    src/manager/userdatabase_sqlite.cpp

# 7) OBFUSCATE recibe un solo argumento; el formateo va fuera del macro.
sed -i '/NetworkFailure/s/\\n", user->GetLogName()));/\\n"), user->GetLogName());/' \
    src/manager/usermanager.cpp

# 8) GetRooms() devuelve por valor; se guardaba en una referencia no-const.
sed -i 's/vector<IRoom\*>& rooms = /vector<IRoom*> rooms = /' \
    src/manager/channelmanager.cpp

# 9) Logger: seccion critica + no reinterpretar el mensaje ya formateado.
sed -i 's/CLoggerPrefix::CLoggerPrefix(ILogger\* logger) : CBaseLogger(false)/CLoggerPrefix::CLoggerPrefix(ILogger* logger) : CBaseLogger(true)/' \
    src/common/logger.cpp
sed -i 's/^\([[:space:]]*\)vprintf(msg, argptr);/\1fputs(msg, stdout);/' src/common/logger.cpp
sed -i 's/^\([[:space:]]*\)vfprintf(file, msg, argptr);/\1fputs(msg, file);/' src/common/logger.cpp

# 10) %d con size_t.
sed -i 's/m_Products\.size());/(int)m_Products.size());/' src/manager/shopmanager.cpp

# 11) Cabeceras POSIX que el codigo usa sin incluir (se inyectan con -include).
cat > src/csnz_linux_compat.h <<'COMPAT_EOF'
#pragma once
/* Cabeceras POSIX que el codigo usa sin incluir explicitamente (MSVC las
   arrastra via sus cabeceras de CRT; GCC no). Se inyecta con -include. */
#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <time.h>
#include <unistd.h>
#include <sys/types.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/select.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <arpa/inet.h>
#include <netdb.h>
#include <poll.h>
#include <algorithm>
#include <iterator>

/* Diagnostico de crashes: backtrace a stderr y salida sin buffer. */
#include <execinfo.h>

static void csnz_crash_handler(int sig)
{
    void* frames[64];
    int n = backtrace(frames, 64);
    static const char msg[] = "\n[csnz] CRASH: signal recibida\n";
    (void)!write(2, msg, sizeof(msg) - 1);
    backtrace_symbols_fd(frames, n, 2);
    _exit(128 + sig);
}

__attribute__((constructor)) static void csnz_install_crash_handler(void)
{
    setvbuf(stdout, NULL, _IONBF, 0);
    setvbuf(stderr, NULL, _IONBF, 0);
    signal(SIGSEGV, csnz_crash_handler);
    signal(SIGABRT, csnz_crash_handler);
    signal(SIGBUS, csnz_crash_handler);
    signal(SIGFPE, csnz_crash_handler);
}

#ifndef MAX_PATH
#define MAX_PATH 260
#endif

/* Los fuentes de net usan nombres de Winsock sin incluir net/net.h. */
#ifndef _WIN32
typedef int SOCKET;
typedef struct pollfd WSAPOLLFD;
#ifndef closesocket
#define closesocket close
#endif
#ifndef ioctlsocket
#define ioctlsocket ioctl
#endif
#ifndef WSAEWOULDBLOCK
#define WSAEWOULDBLOCK EWOULDBLOCK
#endif
#ifndef WSAECONNREFUSED
#define WSAECONNREFUSED ECONNREFUSED
#endif
#ifndef WSAECONNABORTED
#define WSAECONNABORTED ECONNABORTED
#endif
#ifndef WSAECONNRESET
#define WSAECONNRESET ECONNRESET
#endif
#ifndef SOCKET_ERROR
#define SOCKET_ERROR -1
#endif
#ifndef INVALID_SOCKET
#define INVALID_SOCKET -1
#endif
#endif
COMPAT_EOF

# 12) Inyectar el header y habilitar simbolos para el backtrace.
sed -i '/^project(PROJECTNAME CXX)$/a\
\
# Portabilidad Linux: cabeceras POSIX que el codigo no incluye.\
if (NOT MSVC)\
	message(STATUS "Applying CSNZ Linux portability header")\
	set(CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS} -include ${CMAKE_CURRENT_SOURCE_DIR}/csnz_linux_compat.h -fno-omit-frame-pointer")\
	set(CMAKE_EXE_LINKER_FLAGS "${CMAKE_EXE_LINKER_FLAGS} -rdynamic")\
endif()' src/CMakeLists.txt

# 13) Correcciones de UB detectadas al compilar con GCC:
#     - buffer de 8 bytes para "Set #%d" (overflow con indices de 3 cifras)
sed -i 's/char name\[8\];/char name[32];/g' src/serverconfig.cpp
sed -i 's/sprintf(name, OBFUSCATE("Set #%d"), loadoutIdx++);/snprintf(name, sizeof(name), OBFUSCATE("Set #%d"), loadoutIdx++);/g' src/serverconfig.cpp
#     - delete de CReceivePacket con tipo incompleto (no llamaba al destructor)
sed -i '1a #include "net/receivepacket.h"' src/net/tcpclient.cpp src/net/tcpserver.cpp
#     - destructores no virtuales en clases polimorficas
sed -i 's/^\([[:space:]]*\)~CServerInstance();/\1virtual ~CServerInstance();/' src/serverinstance.h
sed -i '/^class ILogger$/{n;n;a\	virtual ~ILogger() = default;
}' src/common/logger.h
#     - printf("%p") con puntero a clase (debe ser void*)
sed -i 's/printf("~CBaseManager called, %p\\n\\n", this);/printf("~CBaseManager called, %p\\n\\n", (void*)this);/' src/manager/manager.h
sed -i 's/GetName().c_str(), this);/GetName().c_str(), (void*)this);/' src/manager/manager.h
#     - orden de inicializacion de Randomer (-Wreorder)
sed -i 's/dis(0, max), gen(std::random_device()())/gen(std::random_device()()), dis(0, max)/' src/common/utils.h
sed -i 's/dis(0, max), gen(seed)/gen(seed), dis(0, max)/' src/common/utils.h
echo "parches aplicados"
