#!/bin/bash
# ---------------------------------------------------------------------------
#  Instalador del egg CSNZ (Counter-Strike Nexon: Zombies / CSNZ_Server)
#  Compila https://github.com/JusicP/CSNZ_Server desde el codigo fuente y
#  prepara la configuracion modular (config/), los backups de BD y start.sh.
# ---------------------------------------------------------------------------
set -euo pipefail

REPO="${GIT_REPO:-https://github.com/JusicP/CSNZ_Server.git}"
REF="${GIT_REF:-main}"
BUILD_TYPE="${BUILD_TYPE:-Release}"
JOBS="${BUILD_JOBS:-2}"
INSTALL_MODE="${INSTALL_MODE:-auto}"
PREBUILT_URL="${PREBUILT_URL:-https://github.com/CaptainJail/CSNZ-Private-Server-for-Pelican/releases/latest/download/csnz-server-linux.tar.gz}"
EOS_DATA_URL="${EOS_DATA_URL:-https://raw.githubusercontent.com/CaptainJail/CSNZ-Private-Server-for-Pelican/main/data/eos-06.11.26.tar.gz}"
HARDENING_URL="${HARDENING_URL:-https://raw.githubusercontent.com/CaptainJail/CSNZ-Private-Server-for-Pelican/main/patches/hardening.patch}"

JQ_VERSION="jq-1.7.1"

echo "======================================================"
echo " Instalador de CSNZ_Server"
echo " Repositorio : ${REPO}"
echo " Version/ref : ${REF}"
echo " Build type  : ${BUILD_TYPE}"
echo " Modo        : ${INSTALL_MODE}"
echo "======================================================"

echo ">> Preparando directorios ..."
mkdir -p /mnt/server/bin /mnt/server/config /mnt/server/backups/db /mnt/server/tools

# Preserva datos que viven dentro de bin/ antes de regenerarlo.
PRESERVE_DIR="/mnt/server/backups/preinstall"
mkdir -p "${PRESERVE_DIR}"
if [ -f /mnt/server/bin/UserDatabase.db3 ]; then
    # .backup incluye el contenido del WAL; si no hay sqlite3, copia tambien -wal/-shm
    if command -v sqlite3 >/dev/null 2>&1 && \
       sqlite3 /mnt/server/bin/UserDatabase.db3 ".backup '${PRESERVE_DIR}/UserDatabase.db3'" >/dev/null 2>&1; then
        echo ">> BD SQLite existente preservada (backup consistente)"
    else
        cp -a /mnt/server/bin/UserDatabase.db3 "${PRESERVE_DIR}/UserDatabase.db3"
        for suffix in -wal -shm; do
            [ -f "/mnt/server/bin/UserDatabase.db3${suffix}" ] && \
                cp -a "/mnt/server/bin/UserDatabase.db3${suffix}" "${PRESERVE_DIR}/UserDatabase.db3${suffix}"
        done
        echo ">> BD SQLite existente preservada"
    fi
fi
if [ -d /mnt/server/bin/Data/Certs ]; then
    cp -a /mnt/server/bin/Data/Certs "${PRESERVE_DIR}/Certs"
    echo ">> Certificados SSL preservados"
fi
PREBUILT_OK=0
if [ "${INSTALL_MODE}" != "source" ] && [ -n "${PREBUILT_URL}" ]; then
    echo ">> Intentando binario precompilado: ${PREBUILT_URL}"
    TMP_DIR="$(mktemp -d)"
    if curl -fsSL --retry 2 --connect-timeout 20 -o "${TMP_DIR}/csnz.tar.gz" "${PREBUILT_URL}"; then
        if tar -tzf "${TMP_DIR}/csnz.tar.gz" 2>/dev/null | grep -qx "bin/CSNZ_Server"; then
            rm -rf /mnt/server/bin
            mkdir -p /mnt/server/bin
            tar -xzf "${TMP_DIR}/csnz.tar.gz" -C /mnt/server
            chmod +x /mnt/server/bin/CSNZ_Server
            PREBUILT_OK=1
            echo ">> Binario precompilado instalado."
        else
            echo ">> AVISO: el archivo descargado no contiene bin/CSNZ_Server."
        fi
    else
        echo ">> AVISO: no se pudo descargar el binario precompilado."
    fi
    rm -rf "${TMP_DIR}"
    if [ "${PREBUILT_OK}" != "1" ] && [ "${INSTALL_MODE}" = "prebuilt" ]; then
        echo ">> ERROR: INSTALL_MODE=prebuilt y no hay binario disponible."
        exit 1
    fi
fi

if [ "${PREBUILT_OK}" != "1" ]; then
export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y --no-install-recommends \
    build-essential \
    cmake \
    git \
    ca-certificates \
    pkg-config \
    zlib1g-dev

# Se compila fuera de /mnt/server cuando se puede (asi no consume la cuota de
# disco del servidor) y se usa /mnt/server/.csnz-build como alternativa.
BUILD_ROOT="/root/csnz-build"
if ! mkdir -p "${BUILD_ROOT}" 2>/dev/null; then
    BUILD_ROOT="/mnt/server/.csnz-build"
    mkdir -p "${BUILD_ROOT}"
fi
export TMPDIR="${BUILD_ROOT}/tmp"
mkdir -p "${TMPDIR}"
cd "${BUILD_ROOT}"

echo ">> Descargando el codigo fuente (${REF}) ..."
rm -rf repo
mkdir repo
cd repo
git init -q
git remote add origin "${REPO}"
if git fetch -q --depth 1 origin "${REF}"; then
    git checkout -q --detach FETCH_HEAD
else
    echo ">> El fetch superficial fallo; descargando el historial completo ..."
    git fetch -q origin
    git checkout -q "${REF}"
fi

echo ">> Actualizando submodulos ..."
git submodule sync --recursive >/dev/null
git submodule update --init --recursive --depth 1 --jobs 4 \
    || git submodule update --init --recursive

# KeyValues y wolfSSL activan -Werror en sus CMakeLists y GCC 12 emite falsos
# positivos con -O3 (maybe-uninitialized / stringop-overflow). Se degradan a
# warnings para que la compilacion no muera por codigo de terceros.
find src -name CMakeLists.txt -type f -print0 \
    | xargs -0 sed -i 's/-Werror/-Wno-error/g'

# El proyecto compila tambien sus tests en el target 'all'; no hacen falta en
# produccion y algunos no enlazan en Linux.
sed -i 's/^[[:space:]]*add_subdirectory(test)/# add_subdirectory(test) # desactivado por el egg/' src/CMakeLists.txt

# udpserver.h declara el tamano de direccion como int; en POSIX recvfrom()
# espera socklen_t* (en Windows socklen_t tambien existe via ws2tcpip.h).
sed -i 's/int m_nLastAddrLen;/socklen_t m_nLastAddrLen;/' src/public/net/udpserver.h

# MSVC acepta "enum X;" como forward declaration, pero C++17 con GCC exige
# tipo subyacente fijo. Se anade ": int" en declaraciones y definiciones.
sed -i -E 's/^enum (RoomTeamNum|RoomReadyStatus|RoomStatus|UserStatus)$/enum \1 : int/' src/definitions.h
sed -i -E 's/^enum (RoomTeamNum|RoomReadyStatus|RoomStatus|UserStatus);$/enum \1 : int;/' src/interface/iroom.h src/interface/iuser.h

# Firmas con std::vector<T>& llamadas con temporales: se pasa a const&.
sed -i 's/std::vector<WeaponPaint>& weaponPaints/const std::vector<WeaponPaint>\& weaponPaints/' \
    src/interface/ipacketmanager.h src/manager/packetmanager.h src/manager/packetmanager.cpp
sed -i 's/std::vector<VoxelConfig>& voxelConfigList/const std::vector<VoxelConfig>\& voxelConfigList/' \
    src/interface/ipacketmanager.h src/manager/packetmanager.h src/manager/packetmanager.cpp

# Lambda que recibe string& y se invoca con un temporal.
sed -i 's/auto lambda = \[\](string& column)/auto lambda = [](const string\& column)/' \
    src/manager/userdatabase_sqlite.cpp

# OBFUSCATE recibe un solo argumento; el formateo va fuera del macro.
sed -i '/NetworkFailure/s/\\n", user->GetLogName()));/\\n"), user->GetLogName());/' \
    src/manager/usermanager.cpp

# GetRooms() devuelve por valor; se guardaba en una referencia no-const.
sed -i 's/vector<IRoom\*>& rooms = /vector<IRoom*> rooms = /' \
    src/manager/channelmanager.cpp

# Logger: el prefijo no usaba seccion critica, asi que los hilos de InitAll
# escribian a la vez en los buffers de formato y vprintf petaba. Se activa el
# mutex y se imprimen los mensajes ya formateados con fputs (sin interpretar %).
sed -i 's/CLoggerPrefix::CLoggerPrefix(ILogger\* logger) : CBaseLogger(false)/CLoggerPrefix::CLoggerPrefix(ILogger* logger) : CBaseLogger(true)/' src/common/logger.cpp
sed -i 's/^\([[:space:]]*\)vprintf(msg, argptr);/\1fputs(msg, stdout);/' src/common/logger.cpp
sed -i 's/^\([[:space:]]*\)vfprintf(file, msg, argptr);/\1fputs(msg, file);/' src/common/logger.cpp
# %d con size_t (mismo origen del problema): se castea.
sed -i 's/m_Products\.size());/(int)m_Products.size());/' src/manager/shopmanager.cpp



# Buffer de 8 bytes para "Set #%d": overflow con indices de 3 cifras.
sed -i 's/char name\[8\];/char name[32];/g' src/serverconfig.cpp
sed -i 's/sprintf(name, OBFUSCATE("Set #%d"), loadoutIdx++);/snprintf(name, sizeof(name), OBFUSCATE("Set #%d"), loadoutIdx++);/g' src/serverconfig.cpp
# delete de CReceivePacket con tipo incompleto: no llamaba al destructor.
sed -i '1a #include "net/receivepacket.h"' src/net/tcpclient.cpp src/net/tcpserver.cpp
# Destructores no virtuales en clases polimorficas.
sed -i 's/^\([[:space:]]*\)~CServerInstance();/\1virtual ~CServerInstance();/' src/serverinstance.h
sed -i '/^class ILogger$/{n;n;a\	virtual ~ILogger() = default;
}' src/common/logger.h
# printf("%p") con puntero a clase.
sed -i 's/printf("~CBaseManager called, %p\\n\\n", this);/printf("~CBaseManager called, %p\\n\\n", (void*)this);/' src/manager/manager.h
sed -i 's/GetName().c_str(), this);/GetName().c_str(), (void*)this);/' src/manager/manager.h
# Orden de inicializacion de Randomer.
sed -i 's/dis(0, max), gen(std::random_device()())/gen(std::random_device()()), dis(0, max)/' src/common/utils.h
sed -i 's/dis(0, max), gen(seed)/gen(seed), dis(0, max)/' src/common/utils.h
# El codigo usa funciones POSIX (strncasecmp, va_list, close, EWOULDBLOCK...)
# sin incluir sus cabeceras, algo que MSVC tolera pero GCC no. Se fuerza la
# inclusion de estas cabeceras en todas las unidades de compilacion C++.
COMPAT_HEADER="${BUILD_ROOT}/csnz_linux_compat.h"
cat > "${COMPAT_HEADER}" <<'COMPAT_EOF'
#ifndef CSNZ_LINUX_COMPAT_H
#define CSNZ_LINUX_COMPAT_H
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

/* La libreria net compila utils.cpp sin el PCH (main.h), que es quien aporta
   estas cabeceras de la STL en el target principal. */
#include <algorithm>
#include <iterator>

/* Diagnostico de crashes: volcado de pila y salida sin buffer para que el
   panel muestre el log completo antes de morir. */
#include <execinfo.h>
#include <signal.h>
#include <unistd.h>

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

/* main.h lo define solo para el target principal; la libreria net se
   compila sin PCH y necesita el mismo valor para no romper la ABI. */
#ifndef MAX_PATH
#define MAX_PATH 260
#endif

/* Los fuentes de net usan los nombres de Winsock (closesocket, WSAEWOULDBLOCK...)
   sin incluir net/net.h; en Linux se mapean aqui a sus equivalentes POSIX. */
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
#endif
COMPAT_EOF

# Endurecimiento (limites del parser y try/catch del dispatch): parche aparte.
if [ -n "${HARDENING_URL}" ]; then
    echo ">> Aplicando parche de hardening ..."
    if curl -fsSL --retry 2 --connect-timeout 20 -o "${BUILD_ROOT}/hardening.patch" "${HARDENING_URL}"; then
        if git apply --whitespace=nowarn "${BUILD_ROOT}/hardening.patch"; then
            echo ">> Hardening aplicado."
        else
            echo ">> AVISO: no se pudo aplicar el hardening; se continua sin el."
        fi
    else
        echo ">> AVISO: no se pudo descargar el hardening."
    fi
fi
echo ">> Configurando CMake ..."
cmake -S src -B build \
    -DCMAKE_BUILD_TYPE="${BUILD_TYPE}" \
    -DCMAKE_CXX_FLAGS="-include ${COMPAT_HEADER} -fno-omit-frame-pointer" \
    -DCMAKE_EXE_LINKER_FLAGS="-rdynamic" \
    -DBUILD_TESTKV=OFF \
    -DSERVER_USE_GUI=OFF \
    -DSERVER_PUBLIC=OFF \
    -DSERVER_DBSQLITE=ON \
    -DSERVER_DB_PROXY=OFF

echo ">> Compilando (esto puede tardar entre 10 y 30 minutos) ..."
if [ "${JOBS}" -gt 0 ] 2>/dev/null; then
    cmake --build build --parallel "${JOBS}" \
        || { echo ">> ERROR: fallo la compilacion (revisa las lineas 'error:' de arriba)"; exit 1; }
else
    cmake --build build --parallel \
        || { echo ">> ERROR: fallo la compilacion (revisa las lineas 'error:' de arriba)"; exit 1; }
fi

if [ ! -f bin/CSNZ_Server ]; then
    echo ">> ERROR: la compilacion no genero bin/CSNZ_Server"
    exit 1
fi


rm -rf /mnt/server/bin
mkdir -p /mnt/server/bin
cp -a bin/. /mnt/server/bin/
chmod +x /mnt/server/bin/CSNZ_Server
fi # fin de la rama de compilacion

# Restaura lo preservado
if [ -f "${PRESERVE_DIR}/UserDatabase.db3" ]; then
    cp -a "${PRESERVE_DIR}/UserDatabase.db3" /mnt/server/bin/UserDatabase.db3
    # quita WAL/SHM viejos y restaura los preservados si el backup fue por copia
    rm -f /mnt/server/bin/UserDatabase.db3-wal /mnt/server/bin/UserDatabase.db3-shm
    for suffix in -wal -shm; do
        if [ -f "${PRESERVE_DIR}/UserDatabase.db3${suffix}" ]; then
            cp -a "${PRESERVE_DIR}/UserDatabase.db3${suffix}" "/mnt/server/bin/UserDatabase.db3${suffix}"
        fi
    done
    echo ">> BD SQLite restaurada"
fi
if [ -d "${PRESERVE_DIR}/Certs" ]; then
    mkdir -p /mnt/server/bin/Data
    cp -a "${PRESERVE_DIR}/Certs" /mnt/server/bin/Data/Certs
    echo ">> Certificados SSL restaurados"
fi

# Pack de datos del release EoS (metadatos/tablas que espera el cliente
# 22.07.2026). Solo datos: no toca el binario ni los fragmentos existentes.
if [ -n "${EOS_DATA_URL}" ]; then
    echo ">> Aplicando pack de datos EoS ..."
    EOS_TMP="$(mktemp -d)"
    if curl -fsSL --retry 2 --connect-timeout 20 -o "${EOS_TMP}/eos.tar.gz" "${EOS_DATA_URL}"; then
        if tar -tzf "${EOS_TMP}/eos.tar.gz" >/dev/null 2>&1; then
            tar -xzf "${EOS_TMP}/eos.tar.gz" -C /mnt/server
            echo ">> Datos EoS aplicados (bin/Data y tablas)."
        else
            echo ">> AVISO: el pack EoS no es un tar.gz valido."
        fi
    else
        echo ">> AVISO: no se pudo descargar el pack EoS; se usan los datos del repo."
    fi
    rm -rf "${EOS_TMP}"
fi

# jq estatico para fusionar los fragmentos de configuracion en el arranque.
JQ_REMOTE=""
case "$(uname -m)" in
    x86_64|amd64)   JQ_REMOTE="jq-linux-amd64" ;;
    aarch64|arm64)  JQ_REMOTE="jq-linux-arm64" ;;
    armv7l|armv7)   JQ_REMOTE="jq-linux-armhf" ;;
    *)              JQ_REMOTE="" ;;
esac
if [ -n "${JQ_REMOTE}" ]; then
    if [ ! -x /mnt/server/tools/jq ] || ! /mnt/server/tools/jq --version >/dev/null 2>&1; then
        echo ">> Descargando jq (${JQ_REMOTE}) ..."
        curl -fsSL --retry 3 --connect-timeout 20 \
            -o /mnt/server/tools/jq \
            "https://github.com/jqlang/jq/releases/download/${JQ_VERSION}/${JQ_REMOTE}" \
            || rm -f /mnt/server/tools/jq
        if [ -f /mnt/server/tools/jq ]; then
            chmod +x /mnt/server/tools/jq
            if ! /mnt/server/tools/jq --version >/dev/null 2>&1; then
                echo ">> AVISO: jq no se pudo ejecutar; se usara el modo simple."
                rm -f /mnt/server/tools/jq
            fi
        fi
    fi
fi

# Fragmentos de configuracion por modulos. Solo se crean los que falten:
# en reinstalaciones se conservan las ediciones del usuario.
if [ -x /mnt/server/tools/jq ]; then
    JQ=/mnt/server/tools/jq
    SRC_CFG=/mnt/server/bin/ServerConfig.json

    make_frag() { # nombre + filtro jq
        local out="/mnt/server/config/$1"
        if [ ! -f "${out}" ]; then
            "${JQ}" "$2" "${SRC_CFG}" > "${out}"
        fi
    }

    echo ">> Generando fragmentos de configuracion (los que falten) ..."
    make_frag "00-server.json"      'del(.Metadata, .DefaultUser, .Notices, .Surveys, .NameBlacklist, .GameMatch, .Room, .DedicatedServerWhitelist, .MiniGames, .FlockingFlyerType) | with_entries(select(.value != null))'
    make_frag "10-metadata.json"    '{Metadata: .Metadata} | with_entries(select(.value != null))'
    make_frag "20-defaultuser.json" '{DefaultUser: .DefaultUser} | with_entries(select(.value != null))'
    make_frag "30-notices.json"     '{Notices: .Notices, Surveys: .Surveys, NameBlacklist: .NameBlacklist} | with_entries(select(.value != null))'
    make_frag "40-gamematch.json"   '{GameMatch: .GameMatch} | with_entries(select(.value != null))'
    make_frag "50-room.json"        '{Room: .Room, DedicatedServerWhitelist: .DedicatedServerWhitelist} | with_entries(select(.value != null))'
    make_frag "60-minigames.json"   '{MiniGames: .MiniGames, FlockingFlyerType: .FlockingFlyerType} | with_entries(select(.value != null))'
    if [ ! -f /mnt/server/config/90-overrides.json ]; then
        printf '{}\n' > /mnt/server/config/90-overrides.json
    fi
else
    echo ">> AVISO: jq no disponible; se usara un unico archivo de configuracion."
    if [ ! -f /mnt/server/config/00-server.json ]; then
        cp /mnt/server/bin/ServerConfig.json /mnt/server/config/00-server.json
    fi
fi

if [ ! -f /mnt/server/config/README.md ]; then
    cat > /mnt/server/config/README.md <<'CONFIG_README'
# Configuracion modular de CSNZ_Server

El servidor lee `bin/ServerConfig.json`, pero ese archivo es **generado** en cada
arranque a partir de los fragmentos de este directorio (estilo `config.yml` de
plugins de Minecraft). Edita los fragmentos, no el archivo generado.

| Archivo | Contenido |
| --- | --- |
| `00-server.json` | Ajustes generales: HostName, IP, MaxPlayers, WelcomeMessage, InventorySlotMax, CheckClientBuild, SSL, Crypt, BanListMaxSize... |
| `10-metadata.json` | Flags de `Metadata` (que tablas/paquetes se envian al cliente). |
| `20-defaultuser.json` | `DefaultUser`: items por defecto, loadouts, buymenu, puntos. |
| `30-notices.json` | `Notices`, `Surveys`, `NameBlacklist`. |
| `40-gamematch.json` | `GameMatch`: coeficientes de exp/puntos y bonus. |
| `50-room.json` | `Room` y `DedicatedServerWhitelist`. |
| `60-minigames.json` | `MiniGames`, `FlockingFlyerType`. |
| `90-overrides.json` | Parches libres: se aplica al final y sobrescribe lo anterior. |

Notas:

- Puedes usar comentarios `#` en lineas completas; se eliminan antes de fusionar.
- La fusion es profunda: los objetos se combinan y los arrays se reemplazan.
- Las variables del panel (IP, MaxPlayers, puerto...) se aplican **despues** del
  merge y tienen prioridad sobre estos archivos.
- El puerto lo fija la allocation del servidor (`SERVER_PORT`); no lo pongas aqui.
- Si un fragmento tiene JSON invalido o falta un campo obligatorio, el servidor
  **no arranca** y el error indica el archivo/campo.
- `bin/ServerConfig.json` se regenera en cada arranque; no lo edites.
- Recarga sin reiniciar: comando `dbreload` en la consola (recarga config y
  managers; es peligroso, hazlo sin jugadores conectados).
CONFIG_README
fi

if [ "${PREBUILT_OK}" = "1" ]; then
    cat > /mnt/server/BUILD_INFO.txt <<EOF
Modo        : prebuilt
Origen      : ${PREBUILT_URL}
Instalado   : $(date -u '+%Y-%m-%d %H:%M:%S UTC')
EOF
else
    cat > /mnt/server/BUILD_INFO.txt <<EOF
Repositorio : ${REPO}
Referencia  : ${REF}
Commit      : $(git rev-parse HEAD)
Build type  : ${BUILD_TYPE}
Compilado   : $(date -u '+%Y-%m-%d %H:%M:%S UTC')
EOF
fi

echo ">> Creando start.sh ..."
cat > /mnt/server/start.sh <<'START_SH'
#!/bin/bash
# ---------------------------------------------------------------------------
#  CSNZ_Server - arranque para Pelican / Pterodactyl
# ---------------------------------------------------------------------------
#  1) Genera bin/ServerConfig.json fusionando los fragmentos de config/
#     (config por modulos, estilo config.yml de plugins de Minecraft) con jq.
#  2) Aplica las variables del panel con tipos seguros (jq, sin sed).
#  3) Valida el JSON resultante antes de arrancar.
#  4) Programa backups periodicos de la BD SQLite y limpieza de logs.
#  5) Si jq no esta disponible, usa el modo simple: parchea el JSON con sed.
# ---------------------------------------------------------------------------
set -u

BASE_DIR="$(cd "$(dirname "$0")" && pwd)"
BIN_DIR="${BASE_DIR}/bin"
CFG="${BIN_DIR}/ServerConfig.json"
TOOLS_DIR="${BASE_DIR}/tools"
JQ_BIN="${TOOLS_DIR}/jq"
BACKUP_DIR="${BASE_DIR}/backups/db"

CONFIG_DIR="${CONFIG_DIR:-config}"
case "${CONFIG_DIR}" in
    /*) ;;
    *) CONFIG_DIR="${BASE_DIR}/${CONFIG_DIR}" ;;
esac

DB_BACKUP_MINUTES="${DB_BACKUP_MINUTES:-60}"
DB_BACKUP_KEEP="${DB_BACKUP_KEEP:-7}"
LOG_RETENTION_DAYS="${LOG_RETENTION_DAYS:-7}"

log()  { echo "[start] $*"; }
warn() { echo "[start] AVISO: $*"; }
die()  { echo "[start] ERROR: $*" >&2; exit 1; }

TMP_WORK=""
cleanup_tmp() { [ -n "${TMP_WORK}" ] && rm -rf "${TMP_WORK}" 2>/dev/null; }
trap cleanup_tmp EXIT

[ -d "${BIN_DIR}" ] || die "no existe ${BIN_DIR}. Reinstala el servidor desde el panel."
cd "${BIN_DIR}" || die "no se puede entrar en ${BIN_DIR}"
RUNTIME=""
if [ -x ./CSNZ_Server ]; then
    RUNTIME="linux"
elif [ -f ./CSNZ_Server.exe ] && command -v wine >/dev/null 2>&1; then
    RUNTIME="wine"
else
    if [ -f ./CSNZ_Server.exe ]; then
        die "existe ./CSNZ_Server.exe pero wine no esta instalado en esta imagen. Borra el .exe o usa la imagen wine_latest."
    fi
    die "no existe ./CSNZ_Server (Linux). Reinstala o sube el binario al panel."
fi

# En Linux el binario se llama tools/jq; el fallback .exe permite probar los
# scripts desde Git Bash en Windows.
if [ -x "${TOOLS_DIR}/jq" ]; then
    JQ_BIN="${TOOLS_DIR}/jq"
elif [ -x "${TOOLS_DIR}/jq.exe" ]; then
    JQ_BIN="${TOOLS_DIR}/jq.exe"
else
    JQ_BIN=""
fi

# ---------------------------------------------------------------------------
#  Utilidades de conversion (valores -> JSON seguro)
# ---------------------------------------------------------------------------
num_or_null() {
    local v
    v="$(printf '%s' "${1:-}" | tr -cd '0-9')"
    if [ -n "${v}" ]; then printf '%s' "${v}"; else printf 'null'; fi
}

bool_or_null() {
    case "${1:-}" in
        1|true|TRUE|True|yes|YES|on|ON)    printf 'true'  ;;
        0|false|FALSE|False|no|NO|off|OFF) printf 'false' ;;
        *) printf 'null' ;;
    esac
}

# ---------------------------------------------------------------------------
#  Modo jq: fragmentos + variables + validacion
# ---------------------------------------------------------------------------
apply_env_overrides() {
    local file="$1" tmp="${1}.tmp"
    local ip port wm
    ip="${CSNZ_IP:-127.0.0.1}"
    port="$(num_or_null "${SERVER_PORT:-30002}")"
    [ "${port}" = "null" ] && port="30002"
    wm="${WELCOME_MESSAGE:-}"

    "${JQ_BIN}" -c \
        --arg ip "${ip}" \
        --arg port "${port}" \
        --arg wm "${wm}" \
        --argjson maxp "$(num_or_null "${MAX_PLAYERS:-}")" \
        --argjson inv "$(num_or_null "${INVENTORY_SLOTS:-}")" \
        --argjson reg "$(num_or_null "${MAX_REGISTRATIONS_PER_IP:-}")" \
        --argjson ban "$(num_or_null "${BAN_LIST_MAX:-}")" \
        --argjson ts "$(num_or_null "${ALLOWED_CLIENT_TIMESTAMP:-}")" \
        --argjson launcher "$(num_or_null "${ALLOWED_LAUNCHER_VERSION:-}")" \
        --argjson connect "$(num_or_null "${ROOM_CONNECTING_METHOD:-}")" \
        --argjson cc "$(bool_or_null "${CHECK_CLIENT_BUILD:-}")" \
        --argjson ssl "$(bool_or_null "${ENABLE_SSL:-}")" \
        --argjson crypt "$(bool_or_null "${ENABLE_CRYPT:-}")" \
        '
        .IP = $ip
        | .Port = $port
        | .WelcomeMessage = $wm
        | (if $maxp != null then .MaxPlayers = $maxp else . end)
        | (if $inv != null then .InventorySlotMax = $inv else . end)
        | (if $reg != null then .MaxRegistrationsPerIP = $reg else . end)
        | (if $ban != null then .BanListMaxSize = $ban else . end)
        | (if $ts != null then .AllowedClientTimestamp = $ts else . end)
        | (if $launcher != null then .AllowedLauncherVersion = $launcher else . end)
        | (if $connect != null then .Room.HostConnectingMethod = $connect else . end)
        | (if $cc != null then .CheckClientBuild = $cc else . end)
        | (if $ssl != null then .SSL = $ssl else . end)
        | (if $crypt != null then .Crypt = $crypt else . end)
        ' "${file}" > "${tmp}" && mv -f "${tmp}" "${file}"
}

validate_config() {
    local file="$1" spec key type
    for spec in \
        "IP:string" \
        "Port:string" \
        "WelcomeMessage:string" \
        "MaxPlayers:number" \
        "InventorySlotMax:number" \
        "MaxRegistrationsPerIP:number" \
        "BanListMaxSize:number" \
        "AllowedClientTimestamp:number" \
        "AllowedLauncherVersion:number" \
        "CheckClientBuild:boolean" \
        "SSL:boolean" \
        "Crypt:boolean" \
        "Room.HostConnectingMethod:number"; do
        key="${spec%:*}"
        type="${spec#*:}"
        if ! "${JQ_BIN}" -e --arg k "${key}" --arg t "${type}" \
            'getpath($k | split(".")) as $v | ($v | type) == $t' "${file}" >/dev/null 2>&1; then
            die "config invalida: '${key}' debe ser de tipo ${type}. Revisa ${CONFIG_DIR} (o 90-overrides.json)."
        fi
    done
}

build_config_with_jq() {
    local work merged rc=0 f base
    work="${BASE_DIR}/.config-tmp.$$"
    rm -rf "${work}"
    mkdir -p "${work}" || return 1
    TMP_WORK="${work}"

    # Copia los fragmentos quitando lineas de comentario que empiezan por '#'
    for f in "${CONFIG_DIR}"/*.json; do
        [ -e "${f}" ] || continue
        base="$(basename "${f}")"
        sed -E 's/^[[:space:]]*#.*$//' "${f}" > "${work}/${base}" || rc=1
    done
    if [ "${rc}" -ne 0 ]; then rm -rf "${work}"; return 1; fi

    # Valida cada fragmento por separado para dar un error claro
    for f in "${work}"/*.json; do
        [ -e "${f}" ] || continue
        if ! "${JQ_BIN}" -e 'type == "object"' "${f}" >/dev/null 2>&1; then
            echo "[start] ERROR: JSON invalido en ${CONFIG_DIR}/$(basename "${f}")" >&2
            rm -rf "${work}"
            return 1
        fi
    done

    merged="${work}/merged.json"
    if ! "${JQ_BIN}" -s 'reduce .[] as $x ({}; . * $x)' "${work}"/*.json > "${merged}" 2>"${work}/error.txt"; then
        echo "[start] ERROR: no se pudieron fusionar los fragmentos de ${CONFIG_DIR}:" >&2
        cat "${work}/error.txt" >&2 2>/dev/null || true
        rm -rf "${work}"
        return 1
    fi

    if ! apply_env_overrides "${merged}"; then
        echo "[start] ERROR: fallo al aplicar las variables del panel" >&2
        rm -rf "${work}"
        return 1
    fi

    validate_config "${merged}"

    [ -f "${CFG}" ] && cp -f "${CFG}" "${CFG}.bak" 2>/dev/null
    mv -f "${merged}" "${CFG}" || { rm -rf "${work}"; return 1; }
    rm -rf "${work}"
    TMP_WORK=""
    return 0
}

# ---------------------------------------------------------------------------
#  Modo simple (sin jq): parcheo con sed sobre bin/ServerConfig.json
# ---------------------------------------------------------------------------
sed_escape() {
    printf '%s' "$1" | sed -e 's/[&@]/\\&/g'
}

apply_string() {
    local key="$1" raw="${2:-}" value
    [ -n "${raw}" ] || return 0
    [ -f "${CFG}" ] || return 0
    value="$(printf '%s' "${raw}" | tr -d '\000-\037' | tr -d '\042\134')"
    value="$(sed_escape "${value}")"
    sed -i -E "s@(\"${key}\"[[:space:]]*:[[:space:]]*)(\"[^\"]*\"|[0-9]+|true|false)@\1\"${value}\"@" "${CFG}"
}

apply_number() {
    local key="$1" raw="${2:-}" value
    [ -n "${raw}" ] || return 0
    [ -f "${CFG}" ] || return 0
    value="$(printf '%s' "${raw}" | tr -cd '0-9')"
    [ -n "${value}" ] || return 0
    sed -i -E "s@(\"${key}\"[[:space:]]*:[[:space:]]*)(\"[^\"]*\"|[0-9]+|true|false)@\1${value}@" "${CFG}"
}

apply_bool() {
    local key="$1" raw="${2:-}" value
    [ -n "${raw}" ] || return 0
    [ -f "${CFG}" ] || return 0
    case "${raw}" in
        1|true|TRUE|True|yes|YES|on|ON)    value="true"  ;;
        0|false|FALSE|False|no|NO|off|OFF) value="false" ;;
        *) echo "[start] Valor booleano no valido para ${key}: ${raw}"; return 0 ;;
    esac
    sed -i -E "s@(\"${key}\"[[:space:]]*:[[:space:]]*)(\"[^\"]*\"|[0-9]+|true|false)@\1${value}@" "${CFG}"
}

apply_sed_overrides() {
    apply_string  "IP"                    "${CSNZ_IP:-}"
    apply_string  "Port"                  "${SERVER_PORT:-}"
    apply_string  "WelcomeMessage"        "${WELCOME_MESSAGE:-}"
    apply_number  "MaxPlayers"            "${MAX_PLAYERS:-}"
    apply_number  "InventorySlotMax"      "${INVENTORY_SLOTS:-}"
    apply_number  "MaxRegistrationsPerIP" "${MAX_REGISTRATIONS_PER_IP:-}"
    apply_number  "BanListMaxSize"        "${BAN_LIST_MAX:-}"
    apply_bool    "CheckClientBuild"      "${CHECK_CLIENT_BUILD:-}"
    apply_number  "AllowedClientTimestamp" "${ALLOWED_CLIENT_TIMESTAMP:-}"
    apply_number  "AllowedLauncherVersion" "${ALLOWED_LAUNCHER_VERSION:-}"
    apply_bool    "SSL"                   "${ENABLE_SSL:-}"
    apply_bool    "Crypt"                 "${ENABLE_CRYPT:-}"
    apply_number  "HostConnectingMethod"  "${ROOM_CONNECTING_METHOD:-}"
}

# ---------------------------------------------------------------------------
#  BD: backups periodicos con sqlite3 y limpieza de logs
# ---------------------------------------------------------------------------
backup_once() {
    [ -f "${BIN_DIR}/UserDatabase.db3" ] || return 0
    mkdir -p "${BACKUP_DIR}" 2>/dev/null || return 0
    local ts out
    ts="$(date -u +%Y%m%d-%H%M%S)"
    out="${BACKUP_DIR}/UserDatabase_${ts}.db3"
    if sqlite3 "${BIN_DIR}/UserDatabase.db3" ".backup '${out}'" >/dev/null 2>&1; then
        echo "[backup] BD respaldada en ${out}"
    else
        echo "[backup] AVISO: no se pudo respaldar la BD"
    fi
}

prune_db_backups() {
    local keep="${DB_BACKUP_KEEP}"
    [ "${keep}" -gt 0 ] 2>/dev/null || return 0
    ls -1t "${BACKUP_DIR}"/UserDatabase_*.db3 2>/dev/null \
        | tail -n +"$((keep + 1))" \
        | while read -r old; do rm -f "${old}"; done
}

start_db_backup_loop() {
    if ! [ "${DB_BACKUP_MINUTES}" -gt 0 ] 2>/dev/null; then
        log "backup automatico de BD desactivado"
        return 0
    fi
    if ! command -v sqlite3 >/dev/null 2>&1; then
        warn "sqlite3 no disponible: backup automatico de BD desactivado"
        return 0
    fi
    mkdir -p "${BACKUP_DIR}" 2>/dev/null || true
    backup_once
    prune_db_backups
    (
        while :; do
            sleep "$((DB_BACKUP_MINUTES * 60))" 2>/dev/null || sleep 3600
            backup_once
            prune_db_backups
        done
    ) &
    log "backup automatico de BD cada ${DB_BACKUP_MINUTES} min (retencion ${DB_BACKUP_KEEP})"
}

prune_logs() {
    [ "${LOG_RETENTION_DAYS}" -gt 0 ] 2>/dev/null || return 0
    [ -d "${BIN_DIR}/Logs" ] || return 0
    find "${BIN_DIR}/Logs" -type f -name '*.log' -mtime +"${LOG_RETENTION_DAYS}" -delete 2>/dev/null || true
}

# ---------------------------------------------------------------------------
#  Arranque
# ---------------------------------------------------------------------------
for f in Data/Item.csv Data/MapList.csv Data/GameModeList.csv; do
    [ -f "${f}" ] || die "falta ${BIN_DIR}/${f}. Reinstala el servidor."
done

prune_logs

if [ -n "${JQ_BIN}" ] && [ -d "${CONFIG_DIR}" ] && ls "${CONFIG_DIR}"/*.json >/dev/null 2>&1; then
    build_config_with_jq || die "no se pudo generar bin/ServerConfig.json. Revisa ${CONFIG_DIR} y el error anterior."
    log "config generada desde ${CONFIG_DIR} ($(ls -1 "${CONFIG_DIR}"/*.json | wc -l) fragmentos)"
else
    if [ -z "${JQ_BIN}" ]; then
        warn "jq no disponible: modo simple con sed; los fragmentos de ${CONFIG_DIR} NO se aplicaran."
    fi
    if [ ! -f "${CFG}" ]; then
        if [ -f "${CONFIG_DIR}/00-server.json" ]; then
            cp -f "${CONFIG_DIR}/00-server.json" "${CFG}" || die "no se pudo crear bin/ServerConfig.json"
        else
            die "no existe bin/ServerConfig.json ni ${CONFIG_DIR}/00-server.json"
        fi
    fi
    apply_sed_overrides
    log "config parcheada en modo simple (sin jq)"
fi

start_db_backup_loop

ulimit -n 65535 2>/dev/null || true

log "arrancando CSNZ_Server (puerto ${SERVER_PORT:-?}, IP relay ${CSNZ_IP:-127.0.0.1})"
if [ "${RUNTIME}" = "wine" ]; then
    export WINEPREFIX="${BASE_DIR}/.wine"
    export WINEDEBUG="${WINEDEBUG:--all}"
    if [ ! -d "${WINEPREFIX}" ]; then
        wineboot -u >/dev/null 2>&1 || true
    fi
    log "arrancando CSNZ_Server.exe (Wine, prefijo ${WINEPREFIX})"
    exec wine ./CSNZ_Server.exe
fi
exec ./CSNZ_Server
START_SH

chmod +x /mnt/server/start.sh

cd /
if [ -n "${BUILD_ROOT:-}" ]; then rm -rf "${BUILD_ROOT}"; fi

# El contenedor del servidor corre como usuario sin privilegios (UID del nodo)
# y con el rootfs de solo lectura: solo /home/container es escribible, asi que
# los archivos deben poder escribirse con cualquier UID del contenedor.
chown -R 1000:1000 /mnt/server 2>/dev/null || true
chmod -R a+rwX /mnt/server

echo "======================================================"
echo " Instalacion de CSNZ_Server completada"
echo " Binario  : /home/container/bin/CSNZ_Server"
echo " Config   : /home/container/config/*.json (modular)"
echo " Backups  : /home/container/backups/db"
echo " Arranque : bash start.sh"
echo "======================================================"
