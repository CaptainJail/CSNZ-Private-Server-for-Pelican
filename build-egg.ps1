# Genera egg-csnz-server.json a partir de start.sh e install.sh
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path

$install = [System.IO.File]::ReadAllText("$root\install.sh")
$start   = [System.IO.File]::ReadAllText("$root\start.sh")
if ($install.Contains("__START_SH_BLOCK__")) { throw "install.sh no fue generado desde install.template.sh" }
if (-not $install.Contains($start.TrimEnd())) { throw "install.sh no contiene el start.sh actual" }

function Variable($name, $env, $default, $viewable, $editable, $rules, $description) {
    return [ordered]@{
        name          = $name
        description   = $description
        env_variable  = $env
        default_value = $default
        user_viewable = $viewable
        user_editable = $editable
        rules         = $rules
        field_type    = 'text'
    }
}

$variables = @(
    (Variable 'IP de relay del servidor' 'CSNZ_IP' '127.0.0.1' $true $true 'required|string' 'IP que el servidor anuncia a los clientes para el sistema de relay UDP (campo IP de ServerConfig.json). Por defecto 127.0.0.1. Si tus jugadores no pueden unirse a partidas, pon aqui la IP publica del nodo.'),
    (Variable 'Jugadores maximos' 'MAX_PLAYERS' '100' $true $true 'required|integer|min:1|max:1000' 'Numero maximo de usuarios que pueden iniciar sesion en el servidor (MaxPlayers en ServerConfig.json).'),
    (Variable 'Mensaje de bienvenida' 'WELCOME_MESSAGE' 'https://discord.gg/EvUAY6D' $true $true 'nullable|string|max:255' 'Mensaje mostrado al usuario al iniciar sesion. No uses comillas dobles ni barras invertidas.'),
    (Variable 'Registros maximos por IP' 'MAX_REGISTRATIONS_PER_IP' '3' $true $true 'required|integer|min:1|max:100' 'Cantidad maxima de cuentas que se pueden registrar desde la misma IP (MaxRegistrationsPerIP).'),
    (Variable 'Slots de inventario' 'INVENTORY_SLOTS' '4000' $true $true 'required|integer|min:100|max:20000' 'Tamano maximo del inventario de cada usuario (InventorySlotMax).'),
    (Variable 'Tamano maximo de lista de baneos' 'BAN_LIST_MAX' '300' $true $true 'required|integer|min:10|max:5000' 'Cantidad maxima de nombres en la lista de baneos de un usuario (BanListMaxSize).'),
    (Variable 'Verificar build del cliente' 'CHECK_CLIENT_BUILD' 'false' $true $true 'required|string|in:true,false' 'Activa CheckClientBuild: el servidor solo acepta clientes cuyo timestamp y launcher coincidan con ALLOWED_CLIENT_TIMESTAMP y ALLOWED_LAUNCHER_VERSION.'),
    (Variable 'Timestamp de cliente permitido' 'ALLOWED_CLIENT_TIMESTAMP' '0' $true $true 'required|integer|min:0' 'AllowedClientTimestamp. Solo se usa si CHECK_CLIENT_BUILD=true. Ejemplo: la build 22.07.2026 02:32:54 UTC corresponde al timestamp UNIX 1784687574.'),
    (Variable 'Version de launcher permitida' 'ALLOWED_LAUNCHER_VERSION' '67' $true $true 'required|integer|min:0' 'AllowedLauncherVersion. Solo se usa si CHECK_CLIENT_BUILD=true.'),
    (Variable 'Metodo de conexion de salas' 'ROOM_CONNECTING_METHOD' '2' $true $true 'required|string|in:0,1,2' 'Room.HostConnectingMethod: 0 = solo P2P, 1 = solo servidor dedicado, 2 = P2P o servidor dedicado.'),
    (Variable 'Activar SSL' 'ENABLE_SSL' 'false' $true $true 'required|string|in:true,false' 'Activa el cifrado SSL del servidor. Requiere Data/Certs/server-cert.pem y Data/Certs/server-key.pem en bin/.'),
    (Variable 'Activar cifrado EVP' 'ENABLE_CRYPT' 'false' $true $true 'required|string|in:true,false' 'Activa el cifrado EVP (Crypt). Normalmente debe quedar en false.'),
    (Variable 'Directorio de configuracion' 'CONFIG_DIR' 'config' $true $false 'required|string' 'Carpeta con los fragmentos de configuracion (estilo config.yml de plugins). Edita esos .json desde el gestor de archivos; bin/ServerConfig.json se genera en cada arranque.'),
    (Variable 'Backup de BD: cada cuantos minutos' 'DB_BACKUP_MINUTES' '60' $true $true 'required|integer|min:0|max:1440' 'Cada cuantos minutos se copia UserDatabase.db3 a backups/db con la API de backup de SQLite. 0 desactiva los backups automaticos.'),
    (Variable 'Backup de BD: copias a conservar' 'DB_BACKUP_KEEP' '7' $true $true 'required|integer|min:1|max:100' 'Numero de copias de la BD que se conservan; las mas antiguas se eliminan.'),
    (Variable 'Retencion de logs (dias)' 'LOG_RETENTION_DAYS' '7' $true $true 'required|integer|min:0|max:365' 'Dias de logs que se conservan en bin/Logs. 0 desactiva la limpieza automatica.'),
    (Variable 'Repositorio git' 'GIT_REPO' 'https://github.com/JusicP/CSNZ_Server.git' $false $false 'required|string' 'Repositorio del que se compila el servidor. Solo se usa al instalar/reinstalar.'),
    (Variable 'Version de CSNZ_Server (rama, tag o commit)' 'GIT_REF' 'main' $true $true 'required|string' 'Rama, tag o commit de CSNZ_Server que se compila al instalar. Usa main para la ultima version o el SHA de un commit para congelar una build concreta.'),
    (Variable 'Tipo de build' 'BUILD_TYPE' 'Release' $true $true 'required|string|in:Release,RelWithDebInfo,Debug' 'Configuracion de CMake usada al compilar.'),
    (Variable 'Trabajos de compilacion' 'BUILD_JOBS' '2' $true $true 'required|integer|min:0|max:32' 'Numero de procesos paralelos de compilacion (0 = automatico). Bajalo a 1 si el servidor se queda sin memoria durante la instalacion.'),
    (Variable 'Modo de instalacion' 'INSTALL_MODE' 'auto' $true $true 'required|string|in:auto,prebuilt,source' 'auto: intenta descargar el binario precompilado del release y, si falla, compila desde el codigo fuente. prebuilt: solo descarga (falla si no hay release). source: compila siempre.'),
    (Variable 'URL del binario precompilado' 'PREBUILT_URL' 'https://github.com/CaptainJail/CSNZ-Private-Server-for-Pelican/releases/latest/download/csnz-server-linux.tar.gz' $false $false 'nullable|string' 'Release con bin/ precompilado (generado por el workflow). Vacio desactiva la descarga.'),
    (Variable 'Pack de datos EoS (URL)' 'EOS_DATA_URL' 'https://raw.githubusercontent.com/CaptainJail/CSNZ-Private-Server-for-Pelican/main/data/eos-06.11.26.tar.gz' $false $false 'nullable|string' 'Tar.gz con bin/Data y tablas del release EoS 06.11.26. Se aplica al instalar para que el cliente 22.07.2026 reciba los metadatos correctos. Vacio desactiva el pack.'),
    (Variable 'Parche de hardening (URL)' 'HARDENING_URL' 'https://raw.githubusercontent.com/CaptainJail/CSNZ-Private-Server-for-Pelican/main/patches/hardening.patch' $false $false 'nullable|string' 'Parche con limites en CReceivePacket y try/catch del dispatch de paquetes. Vacio desactiva el hardening.')
)
$egg = [ordered]@{
    '_comment'     = 'Egg no oficial de CSNZ_Server (Counter-Strike Nexon: Zombies) para Pelican Panel / Pterodactyl. La build se compila desde el codigo fuente de https://github.com/JusicP/CSNZ_Server'
    meta           = [ordered]@{ version = 'PTDL_v2'; update_url = $null }
    exported_at    = '2026-12-01T23:45:00+00:00'
    name           = 'Counter-Strike Nexon: Zombies (CSNZ_Server)'
    author         = 'csnz.egg@example.com'
    uuid           = '3f8c2a6e-9d41-4b7a-a2c3-5e6f70819234'  # fijo para que reimportar actualice el mismo egg
    description    = 'Servidor privado CSNZ (Counter-Strike Nexon: Zombies) basado en CSNZ_Server de JusicP. Compila el servidor C++ (Linux) al instalar, usa configuracion modular en config/ (estilo config.yml de plugins: 00-server, 10-metadata, 20-defaultuser...), valida el JSON antes de arrancar, hace backups automaticos de la BD SQLite y rota los logs. Puerto 30002 TCP/UDP.'
    features       = $null
    docker_images  = [ordered]@{ 'Debian 13 (yolks)' = 'ghcr.io/pelican-eggs/yolks:debian' }
    file_denylist  = @()
    startup        = 'bash start.sh'
    config         = [ordered]@{
        files   = '{}'
        startup = '{"done": "Server starts listening"}'
        logs    = '{}'
        stop    = 'shutdown'
    }
    scripts        = [ordered]@{
        installation = [ordered]@{
            script     = $install
            container  = 'ghcr.io/pelican-eggs/installers:debian'
            entrypoint = 'bash'
        }
    }
    variables      = $variables
}

$json = $egg | ConvertTo-Json -Depth 15
[System.IO.File]::WriteAllText("$root\egg-csnz-server.json", $json + "`n", (New-Object System.Text.UTF8Encoding($false)))
Write-Output "Generado: $root\egg-csnz-server.json ($($json.Length) bytes)"
