# Jugar CSNZ desde Android con Winlator

El cliente de **Counter-Strike Nexon: Zombies (CSNZ)** es Windows x86 (motor Source, DirectX 9).
No existe port nativo a Android, pero **Winlator** (Wine + Box86/Box64 + DXVK/VKD3D + Turnip) puede
ejecutarlo. El servidor lo pones aparte (PC, VPS o el egg de este repo) y el móvil solo actúa como
cliente.

> Con los servidores oficiales cerrados, la única forma de jugar es un servidor privado como el de
> este repo (`CSNZ_Server` + egg). El cliente no necesita cuenta de Nexon si el launcher del repack
> lo permite; el registro/login se hace contra el servidor en el propio juego (`/register`, `/login`).

## 1. Requisitos

- **SoC Snapdragon** recomendado (8 Gen 1/2/3 o 7+ Gen 2). En Exynos/MediaTek el soporte de drivers
  Turnip es peor.
- **RAM:** 8 GB o más (12 GB ideal).
- **Almacenamiento:** 10–15 GB libres para el cliente y el contenedor.
- **Winlator 8/10 o fork** (Winlator Frost / Bionic / Cmod). Usa la versión más reciente estable.
- Teclado y ratón (Bluetooth/USB-OTG). En táctil es injugable.

## 2. Crear el contenedor en Winlator

| Ajuste | Valor recomendado |
| --- | --- |
| Windows | Windows 10 |
| Box64 | Preset `Performance` (o `Compatibility` si hay crashes) |
| DX Wrapper | **DXVK** 2.3+ (o 2.4) |
| GPU driver | **Turnip** (Adreno) + `Zink` si tu versión lo permite |
| Resolución | 1280x720 (o 1600x900); escala DPI 100–125 % |
| CPU cores | Todos |
| Audio | ALSA/PulseAudio del contenedor |

## 3. Instalar el cliente

1. Copia la carpeta del cliente CSNZ (repack del servidor privado) a `drive_c/CSNZ`.
   - Consejo: usa un symlink a una carpeta interna del teléfono para no duplicar espacio.
2. Instala dentro del contenedor:
   - **Visual C++ Redistributable 2015–2022 (x86)**.
   - **DirectX End-User Runtime (June 2010)** si el juego lo pide.
   - **.NET Framework 4.x / WebView2** solo si el launcher lo exige.
3. Si el launcher falla, prueba a lanzar **directamente el ejecutable del juego** (`CSNZ.exe` o el
   binario del repack) en vez del launcher de Nexon.

## 4. Lanzar el juego

Prueba primero con argumentos conservadores:

```
-window -w 1280 -h 720 -dxlevel 90 -novid
```

- `-dxlevel 90`: fuerza DirectX 9 (lo que DXVK mejor soporta en Source).
- `-novid`: salta vídeos de intro.
- `-window`: más estable que fullscreen en Wine.

Si arranca, ve subiendo resolución/calidad. Si hay pantalla negra, alterna `DXVK` ↔ `WineD3D` y
prueba otro driver Turnip en la configuración del contenedor.

## 5. Conectar al servidor

1. Servidor: tu PC/VPS con el egg de este repo (puerto de la allocation, por ejemplo 30002).
   Abre **TCP y UDP** en el firewall.
2. En el cliente, configura la IP/puerto del servidor en el launcher o en el archivo de
   configuración del repack (según el cliente: `server.ini`, `config.ini`, `hosts`...).
3. Prueba primero en **LAN** (mismo Wi-Fi) para descartar firewall/NAT.
4. En el juego: `/register usuario contraseña` (contraseña **numérica de 5–15 dígitos**) y `/login`.

## 6. Rendimiento

- Baja sombras, antialiasing y resolución antes que el resto.
- Cierra apps en segundo plano y activa el modo rendimiento del teléfono.
- Vigila la temperatura: el throttling es el principal enemigo en sesiones largas.
- Si el juego va a 20–30 FPS estables, es jugable; si oscila, baja a 960x540.

## 7. Gama media/baja: expectativas reales

El servidor no es el problema (un VPS sobra); el problema es el **cliente** en el móvil.

| Hardware | Viabilidad con Winlator |
| --- | --- |
| Snapdragon 8 Gen 1/2/3, 8–12 GB | Buena; 720p–1080p a 30–60 FPS con ajustes. |
| Snapdragon 7 Gen 1/2/3, 8 GB | Aceptable a 720p bajo, 25–40 FPS según mapa. |
| Snapdragon 6xx / 695, 6 GB | Justo: 480p–640x480, todo en bajo; 15–30 FPS, tirones. |
| Snapdragon 4xx, 4 GB | Muy improbable; el juego puede ni cargar por RAM. |
| MediaTek/Exynos (Mali) | No recomendable: sin Turnip, DXVK rinde mal; pantalla negra/crashes frecuentes. |

Ajustes para el límite (si se quiere intentar):

```
-window -w 640 -h 480 -dxlevel 90 -novid -console
```

- DXVK en modo bajo, sombras/AA off, texturas al mínimo.
- Box64 preset `Compatibility` (más lento pero menos crashes).
- Cerrar todo en segundo plano; 4 GB de RAM suele ser insuficiente.

Conclusión: para jugar de verdad con ese parque de móviles, Winlator no es la vía. Mejor PC nativo,
streaming desde un PC, o un PC en la nube. Winlator queda para quien tenga Snapdragon 7/8.

## 8. Problemas típicos

| Síntoma | Causa / solución |
| --- | --- |
| El launcher no abre | Falta VC++ x86, .NET o WebView2; o el launcher no está parcheado. Lanza el exe del juego directamente. |
| Error de anti-cheat | Usa el cliente/repack pensado para servidores privados (sin XignCode/BlackCipher). |
| Pantalla negra al entrar | Cambia DXVK por WineD3D, actualiza Turnip o prueba `-dxlevel 90`. |
| No ve servidores | IP/puerto mal, firewall, o el cliente espera un master server; usa el launcher del repack. |
| Se cierra al cargar mapa | RAM insuficiente o texturas en calidad alta; baja calidad y cierra apps. |
| Ratón atrapado o invertido | Ajusta "mouse capture" del contenedor y la sensibilidad en el juego. |
| Sin sonido | Configura el driver de audio del contenedor (ALSA/PulseAudio). |

## 9. Alternativa recomendada si algo falla

**Streaming desde PC**: Sunshine en el PC + Moonlight en el móvil. Corre el juego en Windows real
(sin Wine) y el teléfono solo recibe vídeo/input. Es la opción con mejor compatibilidad y latencia
aceptable en 5 GHz/Wi-Fi 6.

## 10. Nota legal

El cliente es propiedad de Nexon/Valve y su uso en emuladores o servidores privados puede ir contra
sus términos de servicio. Esta guía es para un servidor privado propio, sin ánimo comercial.
