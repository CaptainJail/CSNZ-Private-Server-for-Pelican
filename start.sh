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
