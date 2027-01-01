<p align="center">
  <img src="assets/icons/app_icon.png" width="112" alt="Icono de la aplicación Nauterm">
</p>

<h1 align="center">Nauterm</h1>

<p align="center">
  Un terminal de escritorio y cliente SSH y SFTP que mantiene tus datos cifrados y bajo tu control.
</p>

<p align="center">
  <a href="https://github.com/korvect/nauterm/releases"><img alt="Versión en GitHub" src="https://img.shields.io/github/v/release/korvect/nauterm?display_name=tag&sort=semver"></a>
  <a href="LICENSE"><img alt="Licencia con código fuente disponible" src="https://img.shields.io/badge/license-MIT%20with%20Commons%20Clause-blue"></a>
  <img alt="Plataformas: macOS, Linux y Windows" src="https://img.shields.io/badge/platforms-macOS%20%7C%20Linux%20%7C%20Windows-5c6ac4">
</p>

<p align="center">
  <a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a> · <a href="README.zh-Hant.md">繁體中文</a> · Español · <a href="README.eo.md">Esperanto</a>
</p>

Nauterm reúne shells locales, conexiones remotas, transferencia
de archivos, reenvío de puertos, comandos reutilizables y sincronización cifrada
en una sola aplicación de escritorio. Tú decides dónde se guardan tus datos.
Se cifran en el disco y los proveedores de sincronización solo reciben datos
cifrados.

![Espacio de trabajo de Nauterm](assets/screenshots/workspace.png)

> [!IMPORTANT]
> Nauterm está en desarrollo activo. Las versiones de la serie `0.x` pueden
> cambiar el formato de la configuración o de los datos guardados. Lee las
> notas de la versión antes de actualizar en un equipo del que dependas.
> La prioridad actual es perfeccionar las funciones existentes.

## Dos clientes, un núcleo común

Los dos clientes de escritorio ofrecen las mismas funciones y comparten el
núcleo en Rust. Cada uno usa una tecnología de interfaz diferente.

| Cliente | Interfaz | Nombre de la versión |
| --- | --- | --- |
| **Nauterm** | Flutter, con acceso al núcleo en Rust mediante FFI | `Nauterm X.Y.Z` |
| **Nauterm RS** | Rust nativo con [GPUI](https://www.gpui.rs) | `Nauterm RS X.Y.Z` |

Cada cliente conserva su propia base de datos local, configuración, credenciales
del sistema y estado del espacio de trabajo. Ambos usan el mismo formato de
sincronización. Puedes compartir equipos y otros recursos si configuras el
mismo destino de sincronización y la misma clave maestra en los dos.

## Funciones

**Terminal y conexiones**

- Shells locales y conexiones SSH, Mosh, Telnet y serie.
- Pestañas, paneles divididos y navegación por espacios de trabajo.
- Eco local predictivo y adaptativo para conexiones SSH con latencia alta.
- Verificación de claves de equipos mediante un archivo `known_hosts` gestionado por Nauterm.
- Contraseñas, claves privadas, certificados, llaves de seguridad FIDO2,
  identidades reutilizables, proxies y comandos de inicio.
- SSH poscuántico: intercambio de claves `mlkem768x25519` y `sntrup761x25519`,
  y claves híbridas `MLDSA44-ED25519` y `MLDSA87-P384` compatibles con
  OpenSSH 10.7.
- Reenvío de puertos local, remoto y dinámico (SOCKS5).
- Apertura de enlaces `ssh://`, `sftp://` y `telnet://` desde otras aplicaciones.

**Archivos y tareas cotidianas**

- Explorador SFTP con transferencias simultáneas, por bloques y reanudables.
- Edición de archivos remotos con tu editor local preferido.
- Importación de equipos desde CSV, OpenSSH, PuTTY, MobaXterm y SecureCRT.
- Paquetes de fragmentos de código de ámbito global, por grupo o por equipo.
- Búsqueda en el historial del shell y grabaciones cifradas opcionales del
  terminal.
- Temas claros y oscuros para el terminal, con tipografías y colores personalizables.

**Sincronización y copias de seguridad cifradas**

- Repositorios de GitHub y Gists privados.
- Almacenamiento compatible con S3 (Amazon S3, Cloudflare R2, Backblaze B2,
  Wasabi, DigitalOcean Spaces, MinIO y otros).
- WebDAV, Azure Blob Storage, Google Cloud Storage, Google Drive, OneDrive y Dropbox.
- Sincronización automática, estrategias de combinación, historial de versiones
  y una copia de seguridad local antes de cada sincronización.

**Asistente de IA opcional (alfa)**

- Protocolos de OpenAI, Anthropic, Google Gemini y Ollama.
- Conversaciones con el contexto del terminal activo y preparación de comandos.
- Revisión de cada comando generado antes de enviarlo al terminal.
- El asistente se habilita al configurar un proveedor.

> [!NOTE]
> En las versiones oficiales, Google Drive y Google Cloud Storage comparten un
> proyecto de Google OAuth pendiente de verificación y limitado a 100 usuarios.
> Al llegar al límite, los nuevos usuarios deberán esperar a que termine la
> verificación para autorizar cualquiera de las dos opciones de Google.
> Los demás proveedores siguen disponibles.

<details>
<summary>Más capturas de pantalla</summary>

![Equipos](assets/screenshots/hosts.png)
![Terminal](assets/screenshots/terminal.png)
![SFTP](assets/screenshots/sftp.png)

</details>

## Instalación

| Plataforma | Arquitecturas | Paquetes |
| --- | --- | --- |
| macOS | Apple Silicon, Intel | DMG, aplicación en ZIP |
| Linux | x86_64, arm64 | AppImage (en `.tar.gz`), DEB, RPM |
| Windows | x86_64, arm64 | Instalador, ZIP portátil |

Android, iOS y la web no son compatibles.

**Homebrew (macOS)**

```sh
brew install --cask korvect/nauterm/nauterm
```

Para actualizar, sigue usando `brew upgrade --cask nauterm`. Así la versión
instalada se mantiene alineada con el cask.

**Descarga manual**

Descarga el paquete de tu plataforma y cliente desde
[GitHub Releases](https://github.com/korvect/nauterm/releases). Cada versión incluye
`SHA256SUMS.txt` para verificar los archivos descargados. AppImage se distribuye en
un archivo `.tar.gz` para conservar el permiso de ejecución. Extráelo antes de ejecutarlo.

**Actualizaciones**

En macOS las actualizaciones se gestionan mediante Sparkle. En Windows y Linux,
los clientes buscan paquetes compatibles en GitHub Releases y verifican su
integridad con las sumas de comprobación publicadas.

## Primeros pasos

1. Crea un equipo local o remoto.
2. Para SSH, indica la dirección, el nombre de usuario y un método de autenticación.
3. Comprueba la huella del servidor antes de confiar en una clave nueva.
4. Desde el equipo, abre un terminal, una sesión SFTP o un reenvío de puertos.
5. Si quieres sincronizar tus datos, abre la sección de sincronización y copias
   de seguridad en **Configuración**.

Para usar Mosh, el equipo remoto necesita un `mosh-server` compatible. Telnet
transmite los datos sin cifrar. Úsalo solo en redes de confianza o a través de un
túnel seguro.

### Enlaces de conexión

Enlaces como `ssh://user@example.com:22`, `sftp://user@example.com/home/user` o
`telnet://example.com:23` abren una sesión temporal con las comprobaciones
habituales de autenticación y de clave del equipo. Puedes abrirlos con Nauterm
ya en ejecución o con la aplicación cerrada.

- Los enlaces SFTP pueden incluir un directorio remoto. Usa la codificación
  porcentual para los espacios y los demás caracteres reservados.
- Las contraseñas incluidas en un enlace se ignoran. Se rechazan las cadenas de
  consulta y los fragmentos.
- En la configuración general, **Aplicación predeterminada para enlaces URL**
  indica si Nauterm es la aplicación predeterminada para cada esquema y permite
  cambiarla. En Windows se abre la configuración del sistema para las aplicaciones
  predeterminadas.
- En Windows, el instalador registra los esquemas. En Linux, los declara el
  archivo de entrada de escritorio.

## Privacidad y seguridad

### Cómo se protegen tus datos

- La base de datos SQLite local se cifra con SQLCipher. La clave aleatoria se guarda
  en el llavero de macOS, en el Administrador de credenciales de Windows o en un
  servicio Secret Service de Linux.
- Las credenciales de conexión y de los proveedores de sincronización se guardan
  en esa base de datos cifrada.
- Las grabaciones del terminal se cifran antes de escribirse en el disco.
- Los datos de sincronización se cifran con una clave aleatoria (DEK de
  sincronización). Tu clave maestra sirve únicamente para cifrar o descifrar esa
  clave y nunca se guarda. Los proveedores solo reciben datos cifrados.

Un sistema operativo comprometido puede acceder a los datos de una aplicación
abierta y desbloqueada. Mantén al día el sistema operativo, el almacén de
credenciales y los servidores.

Al informar de un error, no adjuntes credenciales, claves privadas, archivos
de bases de datos o grabaciones sin procesar del terminal.

### Estadísticas de uso

Las versiones oficiales envían tres eventos de inicio a PostHog para contar el
primer inicio y las instalaciones activas por día o por semana:

- `first_open` se envía una sola vez con la hora del primer inicio.
- `$screen` y `app_started` se envían en cada inicio.

Cada evento incluye un identificador de instalación aleatorio generado por
Nauterm (uno por cliente e independiente del hardware y de las cuentas), el
sistema operativo, el nombre e identificador de la aplicación, la versión, el
número de compilación y la hora del evento. La propiedad `$app_namespace`
distingue los dos clientes.

Nauterm nunca envía datos de equipos, nombres de usuario, contenido del terminal,
comandos, archivos, credenciales, datos de sincronización, conversaciones con la
IA ni registros. GeoIP está desactivado, por lo que no se deduce ninguna
ubicación a partir de tu dirección IP. Las compilaciones sin
`NAUTERM_POSTHOG_API_KEY` no envían eventos.

## Compilación desde el código fuente

### Requisitos

- Flutter `3.50.1` (Dart `3.14`).
- Rust `1.100.1` con `rustfmt` y `clippy` (la versión está fijada en `rust-toolchain.toml`).
- Zig `0.17.1` para compilar la versión fijada de `libghostty-vt 1.0.2`.
- Git, CMake y las herramientas nativas de compilación de escritorio de tu plataforma.

En Linux, instala también `pkg-config` y los paquetes de desarrollo de D-Bus,
GTK 3, udev, X11 y Xi:

```sh
sudo apt install pkg-config libdbus-1-dev libgtk-3-dev libudev-dev libx11-dev libxi-dev
```

Nauterm RS necesita algunos paquetes adicionales en Linux. Consulta
[su README](nauterm-rs/README.md#development).

### Ejecución

```sh
git clone --recurse-submodules https://github.com/korvect/nauterm.git
cd nauterm
flutter pub get

make flutter-run   # Nauterm (Flutter)
make rs-run        # Nauterm RS
```

Para separar los datos de prueba de los que usas normalmente, indica un
directorio de datos independiente:

```sh
NAUTERM_DATA_DIR=/tmp/nauterm-test make flutter-run
NAUTERM_RS_DATA_DIR=/tmp/nauterm-rs-test make rs-run
```

Ejecuta `make help` para ver todos los comandos, incluidos los de empaquetado y
generación de iconos. [CONTRIBUTING.md](CONTRIBUTING.md) explica los ajustes
opcionales de compilación, como los identificadores de cliente OAuth, así como
los comandos de prueba y el proceso de publicación.

### Estructura del repositorio

| Ruta | Contenido |
| --- | --- |
| `lib/` | Cliente Flutter: interfaz, configuración, espacio de trabajo, terminal y enlaces FFI |
| `nauterm-rs/` | Nauterm RS, el cliente GPUI ([README](nauterm-rs/README.md)) |
| `native/nauterm_core/` | Núcleo común en Rust: almacenamiento, criptografía, terminal, SSH, puerto serie, sincronización y transferencias |
| `assets/` | Traducciones, temas, iconos, preajustes y avisos de terceros |
| `macos/`, `linux/`, `windows/` | Lanzadores de Flutter e integración de compilación por plataforma |
| `scripts/` | Scripts de desarrollo, generación de recursos, empaquetado e integración continua |
| `third_party/` | Código fuente de terceros incluido y artefactos nativos verificados |
| `test/`, `test_integration/` | Pruebas unitarias y de widgets de Flutter, y pruebas de integración multiplataforma |

## Plan de desarrollo

- [ ] Registro unificado de capacidades, accesible mediante MCP para agentes
  externos y para el asistente de IA integrado.

## Contribuciones

Se agradecen los informes de errores y las solicitudes de cambios de alcance
concreto, en especial las que mejoran el funcionamiento, la facilidad de uso,
la accesibilidad, el rendimiento, la fiabilidad, la seguridad, la
compatibilidad con plataformas, las traducciones, las pruebas o la documentación.

Las funciones nuevas se evalúan teniendo en cuenta su coste de mantenimiento a
largo plazo. Las propuestas más amplias pueden aplazarse mientras se estabilizan
las funciones existentes. Antes de abrir una solicitud de cambios, busca en la
[lista de incidencias](https://github.com/korvect/nauterm/issues) y lee
[CONTRIBUTING.md](CONTRIBUTING.md).

## Agradecimientos

Nauterm se apoya en estos proyectos de código abierto:

- [alacritty_terminal](https://github.com/alacritty/alacritty) y
  [libghostty-vt](https://github.com/ghostty-org/ghostty) — emulación de terminal.
- [Russh](https://github.com/warp-tech/russh) y
  [russh-sftp](https://github.com/AspectUnk/russh-sftp) — SSH y SFTP en Rust.
- [rusqlite](https://github.com/rusqlite/rusqlite) — SQLite y SQLCipher.
- [keyring-rs](https://github.com/hwchen/keyring-rs) — almacén de credenciales del sistema.
- [Apache OpenDAL](https://github.com/apache/opendal) — acceso al almacenamiento en la nube.
- [GPUI](https://www.gpui.rs) — marco de interfaz de Nauterm RS.
- [NativeAPI](https://github.com/libnativeapi/nativeapi-flutter),
  [lucide_icons_flutter](https://github.com/vqh2602/lucide-flutter-main) y
  [flutter_markdown_plus](https://github.com/foresightmobile/flutter_markdown_plus)
  — integración de escritorio, iconos y Markdown para Flutter.

Gracias a quienes mantienen estos proyectos y contribuyen a ellos.

## Licencia

Nauterm se publica bajo la
[MIT License with Commons Clause License Condition v1.0](LICENSE).

Puedes usar, estudiar, modificar y redistribuir el código fuente. La licencia
prohíbe vender un producto o servicio cuyo valor proceda en gran medida de
Nauterm. Es una **licencia con código fuente disponible, sin aprobación de la OSI
como licencia de código abierto**. Lee la licencia completa antes de redistribuir
Nauterm o darle un uso comercial.
