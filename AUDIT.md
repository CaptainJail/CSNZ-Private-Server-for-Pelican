# Auditoría de CSNZ_Server (JusicP/CSNZ_Server)

Auditoría técnica del servidor público, hecha al portarlo a Linux y ponerlo en producción
(build 2784, commit `739365c`, Debian 12 / GCC 12). El objetivo es que cada punto se pueda
convertir en un *issue* o *PR* contra el repo original sin cambiar el protocolo.

- **Base:** `739365c517d5b884bfc0dd0cab33cf58cbe55ad5` (main, 26/11/2026).
- **Método:** compilación real, ejecución con cliente 22.07.2026, logs, backtrace del crash y
  revisión estática del código.
- **Leyenda:** ✅ = ya corregido en el parche de este repo (`patches/csnz-linux.patch`).

---

## P0 — Seguridad

### P0.1 Lecturas de paquetes sin comprobar límites
- **Dónde:** `src/net/receivepacket.cpp` y todos los handlers (`*manager.cpp`).
- **Problema:** `ReadString`, `ReadUInt*`, `ReadFloat` leen del buffer del cliente sin validar que
  queden bytes. Un paquete malformado (o malicioso) puede leer fuera del buffer.
- **Impacto:** crash remoto o, en el peor caso, corrupción de memoria.
- **Recomendación:** que cada `Read*` compruebe el tamaño restante y lance/registre un error;
  límite máximo de longitud de `ReadString`; añadir fuzzing del parser.

### P0.2 Contraseñas en texto plano ✅
- **Dónde:** `src/manager/userdatabase_sqlite.cpp`.
- **Problema:** la contraseña se guarda tal cual (además, numérica y corta).
- **Impacto:** quien acceda a `UserDatabase.db3` o a un backup tiene todas las cuentas.
- **Recomendación:** hash con salt (SHA-256 + salt o bcrypt/argon2), migración al hacer login.
  Mientras no se pueda, proteger BD/backups y el panel.

### P0.3 Sin límite de intentos de login ✅
- **Dónde:** `src/manager/usermanager.cpp` (`OnLoginPacket`).
- **Problema:** no hay backoff ni bloqueo por IP/usuario.
- **Recomendación:** contador por IP/usuario con retardo progresivo y log de intentos.

### P0.4 Validación débil de IDs/cantidades/slots ✅
- **Dónde:** `itemmanager.cpp`, `userdatabase_sqlite.cpp`, `shopmanager.cpp`.
- **Problema:** se aceptan IDs, cantidades y slots del cliente con comprobaciones parciales.
- **Impacto:** duplicación de items, corrupción de la BD, crashes.
- **Recomendación:** validar contra `Item.csv`/tablas, rangos de slots y cantidades máximas.

### P0.5 Overflow real en `serverconfig.cpp` ✅
- **Dónde:** `char name[8]` + `sprintf(name, "Set #%d", ...)` (dos sitios).
- **Problema:** con índices de 3 cifras escribe fuera del buffer.
- **Recomendación:** buffer mayor + `snprintf` (aplicado en el parche).

### P0.6 Revisar consultas SQL construidas con datos de usuario
- **Dónde:** `userdatabase_sqlite.cpp` (nombres de usuario, clan, etc.).
- **Problema:** la mayoría usa bindings de SQLiteCpp, pero hay SQL concatenado; auditar caso por
  caso y parametrizar todo.

---

## P1 — Estabilidad y comportamiento indefinido

### P1.1 El logger no es thread-safe (crash de arranque) ✅
- **Dónde:** `src/common/logger.cpp`.
- **Problema:** `CLoggerPrefix` se construía con `CBaseLogger(false)` (sin sección crítica);
  `CCompositeLogger` comparte `m_szBuf`; `CConsoleLogger`/`CFileLogger` volvían a pasar el mensaje
  ya formateado a `vprintf`/`vfprintf` con `va_list = NULL`.
- **Evidencia:** SIGSEGV en el arranque, con backtrace:
  `CConsoleLogger::LogVarg ← CCompositeLogger::LogVarg ← CShopManager::Init`.
- **Recomendación:** mutex en el prefijo, `fputs` del mensaje ya formateado, formatos correctos
  (aplicado en el parche).

### P1.2 `delete` de tipo incompleto ✅
- **Dónde:** `src/net/tcpclient.cpp`, `src/net/tcpserver.cpp`.
- **Problema:** `delete msg` con `CReceivePacket` solo declarado hacia delante: no se llama al
  destructor (fuga de `Buffer`).
- **Recomendación:** incluir `net/receivepacket.h` (aplicado).

### P1.3 Destructores no virtuales ✅
- **Dónde:** `CServerInstance`, `ILogger` (y derivados).
- **Problema:** borrar por puntero base es UB.
- **Recomendación:** `virtual ~`.

### P1.4 Formatos variádicos incorrectos
- **Dónde:** `shopmanager.cpp` (`%d` con `size_t`) y otros `Logger().Info(...)`.
- **Problema:** UB de formato; con `%s`/`%p` puede provocar crashes.
- **Recomendación:** `%zu`/casts; idealmente un wrapper `fmt::format` o `std::format`.

### P1.5 Excepciones en el dispatch de paquetes
- **Dónde:** `packetmanager.cpp` y handlers.
- **Problema:** un `json.exception` o `std::out_of_range` en un handler puede terminar el hilo o el
  proceso.
- **Recomendación:** `try/catch` por paquete, log del ID y cierre limpio de la conexión.

### P1.6 Cierre ordenado ✅
- **Dónde:** `main.cpp`.
- **Problema:** `shutdown` por consola existe, pero un SIGTERM directo (timeout del panel) no guarda
  estado ni cierra la BD con calma.
- **Solución:** `SIGTERM`/`SIGINT` ponen un flag `sig_atomic_t`; el bucle principal sale y sigue el
  mismo camino de cierre (join de hilos, `delete CServerInstance`, cierre de BD/sockets).

### P1.7 SQLite y concurrencia ✅ (parcial)
- **Dónde:** `userdatabase_sqlite.cpp`.
- **Problema:** `PRAGMA synchronous=OFF` acelera pero arriesga la BD; no está claro si la conexión
  se usa desde varios hilos.
- **Solución:** `journal_mode=WAL`, `synchronous=NORMAL` y `busy_timeout=5000`; los backups usan la
  API de SQLite (incluyen WAL). Queda pendiente serializar el acceso si se añaden más hilos de BD.

### P1.8 Enums sin tipo subyacente ✅
- **Dónde:** `definitions.h`, `interface/iroom.h`, `interface/iuser.h`.
- **Problema:** `enum RoomStatus;` no es válido en C++17 con GCC.
- **Recomendación:** `enum RoomStatus : int;` (aplicado).

---

## P2 — Build y portabilidad

### P2.1 No compila en Linux sin parche ✅
Faltan includes POSIX que MSVC arrastra: `va_list`, `strncasecmp`, `close`, `EWOULDBLOCK`,
`socklen_t`, `MAX_PATH`, `std::transform`/`istream_iterator`, `<sys/stat.h>`.
- **Recomendación:** añadir los includes en cada archivo (upstreamable); el parche usa un header
  forzado como medida temporal.

### P2.2 `-Werror` en dependencias ✅
`KeyValues` y `wolfSSL` lo activan y GCC 12 da falsos positivos con `-O3`.
- **Recomendación:** `-Wno-error` para terceros o fijar versiones.

### P2.3 Tests siempre compilados ✅
`add_subdirectory(test)` se compila en el target `all` y no enlaza en Linux.
- **Recomendación:** `option(CSNZ_BUILD_TESTS OFF)` y correr `ctest` en CI.

### P2.4 Sin CI ni build reproducible
- **Recomendación:** GitHub Actions (Debian 12, `arm64`, clang), cache de submódulos, artifacts con
  `SHA256SUMS`, `SOURCE_DATE_EPOCH` y `.debug` separado.

### P2.5 Número de build hardcodeado
`src/common/buildnum.cpp` devuelve una constante; no refleja commit/tag.
- **Recomendación:** inyectar `git describe` por CMake.

### P2.6 CMake con supuestos MSVC
PCH, `WIN32`, rutas. Añadir `target_compile_features`, comprobar `CMAKE_CXX_STANDARD`, y separar
flags por target en vez de `CMAKE_CXX_FLAGS` global.

---

## P3 — Arquitectura y mantenimiento

- **Archivos gigantes:** `packetmanager.cpp` (~5.000 líneas), `userdatabase_sqlite.cpp` (~6.500).
  Partir por dominio (shop, quest, clan, inventory) y por tipo de paquete.
- **Singletons globales** (`g_p...`) y acoplamiento fuerte: dificulta tests y el `dbreload`.
- **Parseo repetitivo** con variables `unk` y números mágicos: extraer helpers tipados.
- **RAII:** `new`/`delete` manual; usar `std::unique_ptr` y contenedores.
- **Backend de BD:** `IUserDatabase` permite otros, pero solo hay SQLite; MySQL requeriría
  implementación.
- **Documentación:** `docs/*.md` están bien pero desactualizados en algunos puntos; añadir
  `SECURITY.md` y una matriz de compatibilidad server/cliente.
- **Licencia:** GPLv3; al distribuir binarios hay que ofrecer el código fuente y los parches.

---

## Issues propuestos (para abrir en el upstream)

| # | Título | Severidad |
| --- | --- | --- |
| 1 | Validar límites en `CReceivePacket` (`Read*`) | P0 |
| 2 | Hash de contraseñas con migración | P0 (✅ parche) |
| 3 | Rate limit de login por IP/usuario | P0 (✅ parche) |
| 4 | Validar IDs/cantidades/slots en handlers | P0 (✅ defensa en BD) |
| 5 | `char name[8]` + `sprintf` en `serverconfig.cpp` | P0 (✅ parche) |
| 6 | Logger thread-safe + `fputs` + formatos | P1 (✅ parche) |
| 7 | Incluir `receivepacket.h` donde se hace `delete` | P1 (✅ parche) |
| 8 | Destructores virtuales en clases polimórficas | P1 (✅ parche) |
| 9 | `try/catch` por paquete en el dispatch | P1 |
| 10 | Manejo de SIGTERM con cierre limpio | P1 (✅ parche) |
| 11 | `synchronous=NORMAL` y backups verificados | P1 (✅ WAL/NORMAL) |
| 12 | Soporte Linux upstream (includes POSIX) | P2 (✅ parche) |
| 13 | `-Wno-error` solo para terceros | P2 (✅ parche) |
| 14 | Opción `CSNZ_BUILD_TESTS` + CI | P2 |
| 15 | Número de build desde git | P2 |
| 16 | Partir `packetmanager`/`userdatabase` | P3 |

---

## Cómo se ha verificado

- Compilación real en Debian 12 (GCC 12) con el parche, más smoke test de arranque
  (`Server starts listening`).
- Conexión de cliente real, registro/login, creación de sala y relay UDP.
- Backtrace del SIGSEGV original del logger.
- Diff de warnings del compilador antes/después de los arreglos del parche.
