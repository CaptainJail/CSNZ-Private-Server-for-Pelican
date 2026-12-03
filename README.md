# CSNZ Private Server for Pelican

Repo **no oficial** con todo lo necesario para montar un servidor privado de
**Counter-Strike Nexon: Zombies (CSNZ)** en **Pelican Panel** (y Pterodactyl), usando el
proyecto [JusicP/CSNZ_Server](https://github.com/JusicP/CSNZ_Server) (C++, GPLv3).

Aquí viven:

- El **egg** (`egg-csnz-server.json`) listo para importar.
- Los **scripts** de instalación y arranque (`install.sh`, `start.sh`, plantilla y generador).
- El **parche de portabilidad Linux** (`patches/csnz-linux.patch`) que permite compilar el
  proyecto original en GCC 12 sin tocar el upstream.
- Un **workflow de GitHub Actions** que compila el servidor en Debian 12, hace un smoke test
  real (`Server starts listening`) y publica un release con el binario.

Estado verificado en un nodo real (Debian 12, GCC 12, Pelican, 2026-12-01): la instalación
compila y el servidor arranca con **build 2784**.

## Contenido

| Archivo | Para qué sirve |
| --- | --- |
| `egg-csnz-server.json` | El egg para importar en Pelican/Pterodactyl. **Es el archivo que necesitas.** |
| `install.sh` | Instalador embebido en el egg (referencia/edición). |
| `install.template.sh` | Plantilla del instalador (el bloque `start.sh` se inserta al generar el egg). |
| `start.sh` | Arranque: genera la config, aplica variables, valida, backups y limpieza de logs. |
| `build-egg.ps1` | Regenera `install.sh` y `egg-csnz-server.json`. |
| `patches/csnz-linux.patch` | Parche unificado de portabilidad Linux (lo usa la CI). |
| `patches/apply.sh` | Aplica el parche a mano sobre una copia del upstream (referencia). |
| `patches/hardening.patch` | Endurecimiento: límites en `CReceivePacket`, `ReadString` acotado, try/catch del dispatch, rate limit de login y hash de contraseñas (sha256+salt) con migración y validación de inventario (IDs/cantidades/slots). |
| `data/eos-06.11.26.tar.gz` | Pack de datos del release EoS (metadatos, item/map/shop) que el instalador aplica. |
| `AUDIT.md` | Auditoría técnica del servidor upstream (severidad, evidencia, issues propuestos). |
| `.github/workflows/build-linux.yml` | CI: compila, prueba el arranque y publica releases. |
| `tests/` | Pruebas de sintaxis, merge de fragmentos, validación y modo sin jq. |

## Estructura del repositorio

```
.
├── egg-csnz-server.json
├── install.sh / install.template.sh / start.sh
├── build-egg.ps1
├── patches/
│   ├── csnz-linux.patch
│   └── apply.sh
├── .github/workflows/build-linux.yml
├── tests/
│   ├── run-tests.sh
│   ├── ServerConfig.json
│   ├── ServerConfig.real.json
│   └── tools/jq.exe
└── README.md
```

## Instalación (rápida o compilando)

Por defecto `INSTALL_MODE=auto`: el instalador intenta descargar el binario publicado en el
último release (`PREBUILT_URL`) y, si no existe o falla, compila desde el código fuente. Así una
instalación normal pasa de **10–30 min** a **1–2 min**.

| `INSTALL_MODE` | Comportamiento |
| --- | --- |
| `auto` (por defecto) | Prueba el release; si falla, compila. |
| `prebuilt` | Solo descarga el release (falla si no está disponible). |
| `source` | Compila siempre desde `GIT_REPO`/`GIT_REF`. |

Para que exista el binario, el workflow del repo debe haber publicado un tag `v*`
(ver [CI y releases](#ci-y-releases)). Si aún no hay release, deja `auto` y compilará.

## Requisitos del nodo

- Wings/Pelican en **Linux** (x86_64, arm64 o armv7) con Docker.
- Acceso a internet desde el nodo (apt, GitHub/ghcr.io).
- **CPU:** 2 vCPU o más.
- **RAM:** 4 GB recomendados durante la instalación (`BUILD_JOBS=1` si tienes menos).
- **Disco:** 8 GB recomendados (la compilación usa ~1–2 GB temporales).
- Tiempo de instalación compilando: **10–30 minutos**.

## Importar el egg

### Pelican Panel

1. **Admin → Eggs → Import Egg** y selecciona `egg-csnz-server.json`.
2. Asígnalo a un *nest* (por ejemplo `Counter-Strike`).
3. Revisa en la pestaña **Startup** las variables si quieres cambiar valores por defecto.

### Pterodactyl

1. **Admin → Nests → Import Egg**, sube el JSON y selecciona el nest.

## Crear el servidor

1. **Allocation:** usa el puerto **30002** (TCP). El servidor escucha **TCP y UDP** en el mismo
   puerto; Wings publica ambos protocolos para la asignación.
2. Abre el puerto **30002/TCP** y **30002/UDP** en el firewall del nodo.
3. Recursos: mínimo recomendado **4 GB RAM, 2 CPU y 8 GB de disco**.
4. Crea el servidor e inicia la instalación.

Al terminar verás:

```
 Instalacion de CSNZ_Server completada
 Binario  : /home/container/bin/CSNZ_Server
 Config   : /home/container/config/*.json (modular)
 Backups  : /home/container/backups/db
```

y al arrancar:

```
Server starts listening. Server developers: Jusic, Hardee, NekoMeow, ...
```

## Jugar desde Android (Winlator)

El cliente es Windows, pero **Winlator** (Wine + Box64 + DXVK + Turnip) puede ejecutarlo; el
servidor va aparte. Con los oficiales cerrados, este es el camino para una comunidad privada.
Guía con ajustes, argumentos de lanzamiento y problemas típicos: [`docs/winlator.md`](docs/winlator.md).

## CI y releases

El workflow `.github/workflows/build-linux.yml` se ejecuta:

- en cada push a `main` (compila y sube el artefacto `csnz-server-linux`),
- manualmente (`workflow_dispatch`, con input `upstream_ref`),
- al empujar un tag `v*` → crea un **release** con `csnz-server-linux.tar.gz`.

El release contiene un `bin/` completo (binario + `Data/`, `ServerConfig.json`...). También
puedes compilar en local con Docker:

```bash
docker run --rm -v "$PWD:/repo" -w /work debian:12 bash -c '
  apt-get update && apt-get install -y build-essential cmake git ca-certificates && \
  git clone --recursive https://github.com/JusicP/CSNZ_Server.git upstream && \
  cd upstream && git apply /repo/patches/csnz-linux.patch && \
  find src -name CMakeLists.txt | xargs sed -i "s/-Werror/-Wno-error/g" && \
  cmake -S src -B build -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTKV=OFF && \
  cmake --build build --parallel && \
  cd bin && timeout 30 ./CSNZ_Server | grep "Server starts listening"'
```

## Estructura en el servidor

```
/home/container
├── start.sh                     # genera config, valida, backups y lanza el servidor
├── BUILD_INFO.txt               # repo, ref, commit y fecha de la build
├── config/                      # CONFIG EDITABLE (fragmentos por módulo)
│   ├── 00-server.json
│   ├── 10-metadata.json
│   ├── 20-defaultuser.json
│   ├── 30-notices.json
│   ├── 40-gamematch.json
│   ├── 50-room.json
│   ├── 60-minigames.json
│   ├── 90-overrides.json
│   └── README.md
├── backups/
│   ├── db/                      # copias automáticas de UserDatabase_*.db3
│   └── preinstall/              # copia de la BD/certs previa a una reinstalación
├── tools/jq                     # binario estático para fusionar la config
└── bin/
    ├── CSNZ_Server
    ├── ServerConfig.json        # GENERADO en cada arranque (no editar)
    └── Data/                    # CSV/JSON/SQL del juego y Logs/
```

## Configuración modular (estilo plugins de Minecraft)

Edita los fragmentos de `config/` desde el gestor de archivos del panel. En cada arranque:

1. se eliminan las líneas de comentario que empiezan por `#`,
2. se fusionan en orden alfabético (`*.json`),
3. se aplican las variables del panel (tienen prioridad),
4. se valida el resultado,
5. se escribe `bin/ServerConfig.json` (el anterior se guarda como `.bak`).

| Fragmento | Contenido |
| --- | --- |
| `00-server.json` | HostName, Description, IP, Port, MaxPlayers, WelcomeMessage, InventorySlotMax, CheckClientBuild, AllowedClientTimestamp, SSL, Crypt, BanListMaxSize... |
| `10-metadata.json` | Flags de `Metadata` (qué tablas se envían al cliente). |
| `20-defaultuser.json` | `DefaultUser`: items por defecto, loadouts, buymenu, puntos. |
| `30-notices.json` | `Notices`, `Surveys`, `NameBlacklist`. |
| `40-gamematch.json` | Coeficientes de exp/puntos y bonus por item/clase. |
| `50-room.json` | `Room` y `DedicatedServerWhitelist`. |
| `60-minigames.json` | `MiniGames` y `FlockingFlyerType`. |
| `90-overrides.json` | Parches libres: se aplica al final y sobrescribe lo anterior. |

Ejemplo de `90-overrides.json`:

```json
{
  "MaxPlayers": 32,
  "DedicatedServerWhitelist": ["127.0.0.1", "203.0.113.10"]
}
```

Notas:

- Comentarios solo con `#` al principio de línea (JSON no admite `//` y las URLs lo romperían).
- El merge es profundo: los objetos se combinan y **los arrays se reemplazan**.
- El **puerto no se configura aquí**: lo pone la allocation (`SERVER_PORT`).
- Los campos que también son variables del panel se sobrescriben en cada arranque.
- Si un fragmento es inválido o falta un campo obligatorio, el servidor **no arranca** y el log
  indica el archivo/campo.
- Para aplicar cambios en los fragmentos hay que **reiniciar**. `dbreload` solo recarga el
  `bin/ServerConfig.json` ya generado.

## Base de datos (SQLite)

- El servidor solo soporta **SQLite embebido**, no MySQL/PostgreSQL del panel. La BD es
  `bin/UserDatabase.db3` (esquema en `bin/Data/SQL/`).
- **Backups automáticos:** cada `DB_BACKUP_MINUTES` (60 por defecto) se usa la API de backup de
  SQLite (`sqlite3 .backup`) y se escribe `backups/db/UserDatabase_<fecha>.db3`, conservando las
  últimas `DB_BACKUP_KEEP` (7 por defecto). Se hace uno al arrancar.
- **WAL + `synchronous=NORMAL`:** desde el parche de estabilidad la BD usa `journal_mode=WAL` y
  `synchronous=NORMAL`; las lecturas no bloquean escrituras y no se hace un fsync por cada
  transacción. La API de backup de SQLite incluye el contenido del WAL, así que las copias son
  consistentes.
- **Persistencia al reinstalar:** antes de regenerar `bin/` se copia la BD y `Data/Certs` a
  `backups/preinstall/`; al terminar se restauran en su sitio.
- **Restaurar una copia:** detén el servidor, sustituye `bin/UserDatabase.db3` por la copia, borra
  `bin/UserDatabase.db3-wal` y `bin/UserDatabase.db3-shm` si existen y arranca. El instalador ya
  hace el backup con la API de SQLite y limpia esos ficheros al restaurar.
- Las contraseñas se guardan como `sha256$<salt>$<hash>` (migración automática en el primer login
  con contraseña antigua): protege el fichero, los backups y el acceso al panel; si tu cliente lo
  soporta, activa `CHECK_CLIENT_BUILD`/SSL según corresponda.
- **Apagado ordenado:** `SIGTERM`/`SIGINT` (parar o reiniciar desde el panel) salen del bucle
  principal y cierran la BD y los sockets, en lugar de matar el proceso a la fuerza.

## Variables del egg

| Variable | Por defecto | Descripción |
| --- | --- | --- |
| `CSNZ_IP` | `127.0.0.1` | Campo `IP`: IP que se anuncia para el relay UDP. Si los jugadores no pueden unirse, pon la IP pública del nodo. |
| `MAX_PLAYERS` | `100` | `MaxPlayers`. |
| `WELCOME_MESSAGE` | URL de Discord | `WelcomeMessage` (se aplica con jq; admite caracteres especiales). |
| `MAX_REGISTRATIONS_PER_IP` | `3` | Cuentas registrables por IP. |
| `INVENTORY_SLOTS` | `4000` | `InventorySlotMax`. |
| `BAN_LIST_MAX` | `300` | `BanListMaxSize`. |
| `CHECK_CLIENT_BUILD` | `false` | `CheckClientBuild`. |
| `ALLOWED_CLIENT_TIMESTAMP` | `0` | `AllowedClientTimestamp` (solo con `CHECK_CLIENT_BUILD=true`). |
| `ALLOWED_LAUNCHER_VERSION` | `67` | `AllowedLauncherVersion`. |
| `ROOM_CONNECTING_METHOD` | `2` | `Room.HostConnectingMethod`: `0` P2P, `1` dedicado, `2` ambos. |
| `ENABLE_SSL` | `false` | `SSL` (requiere `bin/Data/Certs/server-cert.pem` y `server-key.pem`). |
| `ENABLE_CRYPT` | `false` | `Crypt`. |
| `CONFIG_DIR` | `config` | Carpeta de fragmentos de configuración. |
| `DB_BACKUP_MINUTES` | `60` | Minutos entre backups de la BD (`0` desactiva). |
| `DB_BACKUP_KEEP` | `7` | Copias de BD a conservar. |
| `LOG_RETENTION_DAYS` | `7` | Días de logs a conservar (`0` desactiva). |
| `GIT_REPO` | repo original | Repositorio a compilar (solo instalación). |
| `GIT_REF` | `main` | Rama, tag o commit a compilar (solo instalación). |
| `BUILD_TYPE` | `Release` | `Release`, `RelWithDebInfo` o `Debug`. |
| `BUILD_JOBS` | `2` | Compilación paralela (`0` = automático). |
| `INSTALL_MODE` | `auto` | `auto` (release y si falla compila), `prebuilt` (solo release), `source` (solo compilar). |
| `PREBUILT_URL` | release del repo | URL del `.tar.gz` con `bin/` precompilado. Vacío desactiva la descarga. |
| `EOS_DATA_URL` | pack del repo | `.tar.gz` con `bin/Data` y tablas del release EoS. Se aplica al instalar. Vacío desactiva el pack. |
| `HARDENING_URL` | parche del repo | Endurecimiento del parser/dispatch. Se aplica al instalar. Vacío lo desactiva. |

> `SERVER_IP` y `SERVER_PORT` son reservadas por el panel; por eso la IP de relay es `CSNZ_IP`.
> El puerto sale de la allocation y se escribe en la config al arrancar.

## Sobre la versión «22.07.2026 – 02:32:54 UTC»

El repositorio original **no publica binarios**: el egg compila una versión concreta según `GIT_REF`.

- `GIT_REF=main` → última versión (recomendado).
- Para congelar una fecha, usa el commit de esa fecha. El último commit anterior al 2026-07-22 es
  `4859a6e73451ccbfce167b1d28deeb0457468ac3` (20/03/2025). Cámbialo en `GIT_REF` y reinstala.

Si esa fecha es la **build del cliente**, puedes exigirla:

```
CHECK_CLIENT_BUILD = true
ALLOWED_CLIENT_TIMESTAMP = 1784687574    (2026-07-22 02:32:54 UTC)
ALLOWED_LAUNCHER_VERSION = <versión de tu launcher>
```

Si no estás seguro, déjalo en `false` (así funciona con cualquier build).

## Datos del release EoS (modos/objetos que faltan)

El egg **aplica automaticamente** el pack `data/eos-06.11.26.tar.gz` al instalar (variable
`EOS_DATA_URL`): descarga y sobrescribe `bin/Data` y las tablas con las del release EoS, sin tocar
los fragmentos de `config/` que ya edites. Asi el cliente 22.07.2026 recibe los metadatos correctos.
El binario Linux del repo es correcto, pero sus tablas (`bin/Data`, `Shop.json`, etc.) pueden no
coincidir con la build de tu cliente. Si faltan modos en el lobby, items o ves
`Unimplemented packet: 194/167/177/123/192` en consola:

1. Consigue el release de datos **`Release_CSNZ_06.11.26_EoS`** (tar del Discord del proyecto).
2. Sube a `/home/container/` un zip con `bin/` (exe opcional, `Data/`, JSON/CSV) y `config/`
   generados desde su `ServerConfig.json`, y **extráelo en la raíz** del servidor.
3. Reinicia: el `start.sh` regenera `bin/ServerConfig.json` desde `config/` y el cliente recibe
   los metadatos EoS.

Notas:

- Esto **no cambia el binario**: sigues usando el Linux compilado (build 2784); solo cambian datos
  y fragmentos de config.
- **Al reinstalar**, el egg vuelve a poner los datos del repo: si usas el pack EoS, vuelve a
  extraerlo después de cada reinstalación. La BD (`bin/UserDatabase.db3`) se conserva.
- Los `Unimplemented packet` que queden son *known issues* del proyecto (armas nuevas,
  Scenario TX, desensamblado), no un fallo de conexión.

## Red y P2P

- Puerto necesario: **30002 TCP + UDP** (o el de tu allocation, siempre ≥ 1024).
- Si los invitados no pueden entrar a una partida: prueba `ROOM_CONNECTING_METHOD=2`, revisa
  `30002/UDP` y pon `CSNZ_IP` con la IP pública.
- Servidores dedicados: revisa `DedicatedServerWhitelist` (en `50-room.json`).

## Logs

- El servidor escribe `bin/Logs/Server_<fecha>.log` (un archivo por arranque). El egg borra los
  más antiguos que `LOG_RETENTION_DAYS` en cada arranque.
- La salida de la consola (y de los backups) se ve en el panel.

## Actualizar

1. Cambia `GIT_REF` y reinstala, o
2. modifica el valor por defecto del egg y reinstala.

Reinstalar **no borra** `config/` (solo crea los fragmentos que falten), y la BD/certs se
preservan y restauran.

## Solución de problemas

| Síntoma | Causa / solución |
| --- | --- |
| Instalación OOM | `BUILD_JOBS=1` y/o subir RAM a 4 GB. |
| **La compilación falla** (`>> ERROR: fallo la compilacion`) | Mira las líneas `error:` del log. Los fallos de `-Werror` ya se evitan; si aparece un error nuevo del código, abre un issue con el log. |
| `exec: wine: not found` | Subiste un `CSNZ_Server.exe` a `bin/` pero la imagen es `debian` (sin Wine). Borra el `.exe` (y DLLs) o usa la imagen `wine_latest`. El egg nuevo prefiere el binario Linux si existe. |
| `AVISO: no se pudo descargar el binario precompilado` | Normal si aún no hay release; en `auto` sigue compilando. Si hay release, revisa que el repo sea accesible y que `PREBUILT_URL` apunte al asset correcto. |
| `No space left on device` | Subir disco (mínimo 8 GB). |
| **No arranca y dice `config invalida`** | Un fragmento de `config/` tiene JSON roto o falta un campo; el mensaje indica cuál. Puedes revisar con `jq . config/*.json`. |
| `jq no disponible` en el log | Se descargó mal en la instalación; el servidor sigue arrancando en **modo simple** (sed) sin aplicar fragmentos. Vuelve a instalar o coloca `jq` en `tools/jq`. |
| El servidor arranca y se cierra | Revisa la consola y `bin/Logs/`; si hay un `[csnz] CRASH` con backtrace, adjúntalo en un issue. |
| `Address already in use` | Puerto ocupado por otra asignación. |
| Clientes no conectan | 30002/TCP en firewall, IP pública y `CSNZ_IP` correctos. |
| La BD se perdió | Revisa `backups/db/` y `backups/preinstall/`; copia la más reciente a `bin/UserDatabase.db3` con el servidor parado. |

## Notas y limitaciones

- Proyecto base: [JusicP/CSNZ_Server](https://github.com/JusicP/CSNZ_Server) (GPLv3). Este repo es
  un envoltorio (egg + scripts + parche); el servidor sigue siendo GPLv3 y su licencia se aplica
  a la parte correspondiente.
- El código original usa funciones POSIX sin incluir sus cabeceras (`va_list`, `strncasecmp`...).
  El parche inyecta `src/csnz_linux_compat.h` vía `-include`, que también mapea los nombres de
  Winsock que usan los fuentes de red (`closesocket`, `WSAEWOULDBLOCK`...) a POSIX y define
  `MAX_PATH` para la librería `net` (que se compila sin PCH).
- Los submódulos (`KeyValues`, `wolfSSL`) activan `-Werror`, y GCC 12 emite falsos positivos con
  `-O3`; el instalador/parche lo degrada a `-Wno-error` y desactiva los tests de compilación
  (`BUILD_TESTKV=OFF` y `add_subdirectory(test)` comentado), que no hacen falta en producción.
- CI en verde: `build-linux` compila en Debian 12, aplica el parche, arranca el binario
  (smoke test) y publica el release con `csnz-server-linux.tar.gz`.
- **Compilación y arranque verificados en un nodo real** (Debian 12, GCC 12, instalación desde
  Pelican, 2026-12-01). El servidor arranca y muestra `Server starts listening` (build 2784).
- El arreglo más importante del parche es del **logger**: `CLoggerPrefix` no usaba sección
  crítica y varios hilos de `InitAll` escribían a la vez en el buffer de formato, lo que hacía
  petar `vprintf` con SIGSEGV durante el arranque.
- MySQL/PostgreSQL real requeriría modificar el proyecto (backend `IUserDatabase`); no es
  configuración del egg.
- **Armas nuevas (Murasame, etc.) = pendiente en el cliente.** Se pueden dar y equipar (p. ej.
  poniendo el ítem en el slot 2 del loadout), pero **no hacen daño**: el cálculo y la lógica del
  arma están en el cliente (`client.dll`/`mp.dll`), no en el servidor. El `WeaponProp.json` del
  release original está vacío y enviar props, `SkinWeapon`, `knifeType` o cambiar el loadout no
  basta. Restaurar su funcionalidad exacta requiere un parche de cliente (en investigación); no es
  algo que se arregle con configuración del egg.
- No uses el servidor con fines comerciales (condición del proyecto original).

## Licencia

- Los scripts del egg y el workflow de este repo: **MIT** (ver `LICENSE`).
- `CSNZ_Server` y los parches aplicados sobre él: **GPLv3** (ver el upstream).
