#!/bin/bash
# Pruebas locales del egg (no forma parte del egg). Usa jq para Windows desde
# tests/tools/jq.exe y Git Bash para ejecutar los scripts.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

JQ="$ROOT/tests/tools/jq.exe"
[ -x "$JQ" ] || { echo "Falta tests/tools/jq.exe"; exit 1; }

TMP="$ROOT/tests/tmp"
rm -rf "$TMP"
mkdir -p "$TMP"

check() { # archivo expr descripcion
    local f="$1" expr="$2" desc="$3"
    if ! "$JQ" -e "$expr" "$f" >/dev/null 2>&1; then
        echo "FALLO: $desc"
        echo "  archivo: $f"
        echo "  expr:    $expr"
        "$JQ" . "$f" 2>/dev/null | head -40
        exit 1
    fi
}

setup_work() {
    local dir="$1"
    rm -rf "$dir"
    mkdir -p "$dir/bin/Data" "$dir/tools" "$dir/config" "$dir/backups/db"
    cp start.sh "$dir/start.sh"
    printf '#!/bin/sh\nexit 0\n' > "$dir/bin/CSNZ_Server"
    chmod +x "$dir/bin/CSNZ_Server"
    printf 'a,b\n1,2\n' > "$dir/bin/Data/Item.csv"
    printf 'a,b\n1,2\n' > "$dir/bin/Data/MapList.csv"
    printf 'a,b\n1,2\n' > "$dir/bin/Data/GameModeList.csv"
    # En Git Bash/MSYS "jq" y "jq.exe" son el mismo archivo (transparencia
    # .exe), asi que se copia solo el .exe y start.sh lo usa como fallback.
    cp "$ROOT/tests/tools/jq.exe" "$dir/tools/jq.exe"
}

make_fragments() {
    local src="$1" out="$2"
    mkdir -p "$out"
    "$JQ" 'del(.Metadata, .DefaultUser, .Notices, .Surveys, .NameBlacklist, .GameMatch, .Room, .DedicatedServerWhitelist, .MiniGames, .FlockingFlyerType) | with_entries(select(.value != null))' "$src" > "$out/00-server.json"
    "$JQ" '{Metadata: .Metadata} | with_entries(select(.value != null))' "$src" > "$out/10-metadata.json"
    "$JQ" '{DefaultUser: .DefaultUser} | with_entries(select(.value != null))' "$src" > "$out/20-defaultuser.json"
    "$JQ" '{Notices: .Notices, Surveys: .Surveys, NameBlacklist: .NameBlacklist} | with_entries(select(.value != null))' "$src" > "$out/30-notices.json"
    "$JQ" '{GameMatch: .GameMatch} | with_entries(select(.value != null))' "$src" > "$out/40-gamematch.json"
    "$JQ" '{Room: .Room, DedicatedServerWhitelist: .DedicatedServerWhitelist} | with_entries(select(.value != null))' "$src" > "$out/50-room.json"
    "$JQ" '{MiniGames: .MiniGames, FlockingFlyerType: .FlockingFlyerType} | with_entries(select(.value != null))' "$src" > "$out/60-minigames.json"
    printf '{}\n' > "$out/90-overrides.json"
}

run_start() { # dir + variables en el entorno
    ( cd "$1" && \
      SERVER_PORT="${SERVER_PORT:-31000}" \
      CSNZ_IP="${CSNZ_IP:-198.51.100.7}" \
      MAX_PLAYERS="${MAX_PLAYERS:-64}" \
      WELCOME_MESSAGE="${WELCOME_MESSAGE:-Hola & mundo | @ test}" \
      MAX_REGISTRATIONS_PER_IP="${MAX_REGISTRATIONS_PER_IP:-5}" \
      INVENTORY_SLOTS="${INVENTORY_SLOTS:-2000}" \
      BAN_LIST_MAX="${BAN_LIST_MAX:-150}" \
      CHECK_CLIENT_BUILD="${CHECK_CLIENT_BUILD:-true}" \
      ALLOWED_CLIENT_TIMESTAMP="${ALLOWED_CLIENT_TIMESTAMP:-1784687574}" \
      ALLOWED_LAUNCHER_VERSION="${ALLOWED_LAUNCHER_VERSION:-70}" \
      ROOM_CONNECTING_METHOD="${ROOM_CONNECTING_METHOD:-1}" \
      ENABLE_SSL="${ENABLE_SSL:-false}" \
      ENABLE_CRYPT="${ENABLE_CRYPT:-false}" \
      bash start.sh )
}

echo "== 1. Sintaxis =="
bash -n start.sh
bash -n install.sh
echo "syntax OK"

echo "== 2. Fusion de fragmentos + variables + overrides + comentarios =="
W="$TMP/work-frag"
setup_work "$W"
make_fragments "$ROOT/tests/ServerConfig.real.json" "$W/config"

# Roundtrip: los fragmentos sin tocar deben reconstruir el JSON original.
"$JQ" -s 'reduce .[] as $x ({}; . * $x)' "$W/config"/*.json > "$TMP/merged.json"
"$JQ" -S . "$TMP/merged.json" > "$TMP/merged.norm"
"$JQ" -S . "$ROOT/tests/ServerConfig.real.json" > "$TMP/orig.norm"
cmp -s "$TMP/merged.norm" "$TMP/orig.norm" || { echo "FALLO: el merge de fragmentos no reproduce el JSON original"; diff "$TMP/orig.norm" "$TMP/merged.norm" | head -30; exit 1; }
echo "roundtrip fragmentos OK"

# comentario con '#' en una linea completa (debe ignorarse)
printf '\n# comentario de prueba\n' >> "$W/config/00-server.json"
# overrides: HostName y MaxPlayers; las variables del panel deben ganar a MaxPlayers
cat > "$W/config/90-overrides.json" <<'EOF'
{
  "HostName": "Servidor Override",
  "MaxPlayers": 999
}
EOF
run_start "$W" >/dev/null 2>&1 || { echo "FALLO: start.sh termino con error"; exit 1; }
CFG="$W/bin/ServerConfig.json"
check "$CFG" '.Port == "31000"' "puerto desde SERVER_PORT"
check "$CFG" '.IP == "198.51.100.7"' "IP desde CSNZ_IP"
check "$CFG" '(.MaxPlayers == 64)' "MAX_PLAYERS gana a 90-overrides"
check "$CFG" '(.WelcomeMessage == "Hola & mundo | @ test")' "WelcomeMessage con caracteres especiales"
check "$CFG" '(.CheckClientBuild == true)' "CheckClientBuild boolean"
check "$CFG" '(.SSL == false) and (.Crypt == false)' "SSL/Crypt boolean"
check "$CFG" '(.AllowedClientTimestamp == 1784687574)' "timestamp numerico"
check "$CFG" '(.InventorySlotMax == 2000)' "InventorySlotMax numerico"
check "$CFG" '(.Room.HostConnectingMethod == 1)' "Room.HostConnectingMethod anidado"
check "$CFG" '(.HostName == "Servidor Override")' "90-overrides se aplica"
check "$CFG" '(.DefaultUser | type) == "object"' "fragmento DefaultUser conservado"
check "$CFG" '(.Metadata | type) == "object"' "fragmento Metadata conservado"
check "$CFG" '(.Notices["1"].Name == "Server information")' "fragmento Notices conservado"
check "$CFG" '(.DedicatedServerWhitelist | length) == 1' "whitelist conservada"
echo "fragmentos OK"

echo "== 3. Fragmento invalido: no arranca y conserva la config anterior =="
W2="$TMP/work-bad"
setup_work "$W2"
make_fragments "$ROOT/tests/ServerConfig.real.json" "$W2/config"
run_start "$W2" >/dev/null 2>&1 || { echo "FALLO: la primera generacion fallo"; exit 1; }
cp "$W2/bin/ServerConfig.json" "$TMP/cfg-antes.json"
echo '{ esto no es json' > "$W2/config/50-room.json"
if ( cd "$W2" && SERVER_PORT=31000 CSNZ_IP=1.2.3.4 MAX_PLAYERS=10 bash start.sh >/dev/null 2>&1 ); then
    echo "FALLO: deberia haber abortado con JSON invalido"
    exit 1
fi
cmp -s "$W2/bin/ServerConfig.json" "$TMP/cfg-antes.json" || { echo "FALLO: la config anterior se modifico"; exit 1; }
echo "aborto controlado OK"

echo "== 4. Modo simple sin jq (sed) =="
W3="$TMP/work-sed"
setup_work "$W3"
rm -f "$W3/tools/jq" "$W3/tools/jq.exe"
cp "$ROOT/tests/ServerConfig.json" "$W3/config/00-server.json"
run_start "$W3" >/dev/null 2>&1 || { echo "FALLO: modo sed con error"; exit 1; }
CFG3="$W3/bin/ServerConfig.json"
check "$CFG3" '.Port == "31000"' "modo sed: puerto string"
check "$CFG3" '(.MaxPlayers == 64)' "modo sed: MaxPlayers numerico"
check "$CFG3" '(.CheckClientBuild == true)' "modo sed: booleano"
echo "modo sed OK"

echo "== 5. Egg: variables nuevas y script embebido =="
EGG="$ROOT/egg-csnz-server.json"
if [ -f "$EGG" ]; then
    "$JQ" -e '.meta.version == "PTDL_v2"' "$EGG" >/dev/null || { echo "FALLO: meta.version"; exit 1; }
    for v in CONFIG_DIR DB_BACKUP_MINUTES DB_BACKUP_KEEP LOG_RETENTION_DAYS CSNZ_IP; do
        "$JQ" -e --arg v "$v" '(.variables | map(.env_variable) | index($v)) != null' "$EGG" >/dev/null \
            || { echo "FALLO: falta la variable $v en el egg"; exit 1; }
    done
    echo "egg OK"
else
    echo "(egg aun no generado; se omite)"
fi
echo "TODO OK"
