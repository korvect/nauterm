<p align="center">
  <img src="assets/icons/app_icon.png" width="112" alt="Bildsimbolo de la aplikaĵo Nauterm">
</p>

<h1 align="center">Nauterm</h1>

<p align="center">
  Labortabla terminalo kaj kliento por SSH kaj SFTP, kiu tenas viajn datumojn ĉifritaj kaj sub via rego.
</p>

<p align="center">
  <a href="https://github.com/korvect/nauterm/releases"><img alt="Eldono ĉe GitHub" src="https://img.shields.io/github/v/release/korvect/nauterm?display_name=tag&sort=semver"></a>
  <a href="LICENSE"><img alt="Permesilo kun disponebla fontkodo" src="https://img.shields.io/badge/license-MIT%20with%20Commons%20Clause-blue"></a>
  <img alt="Platformoj: macOS, Linux kaj Windows" src="https://img.shields.io/badge/platforms-macOS%20%7C%20Linux%20%7C%20Windows-5c6ac4">
</p>

<p align="center">
  <a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a> · <a href="README.zh-Hant.md">繁體中文</a> · <a href="README.es.md">Español</a> · Esperanto
</p>

Nauterm kunigas lokajn ŝelojn, forajn konektojn, dosiertransigon, pordplusendon,
reuzeblajn komandojn kaj ĉifritan sinkronigon en unu labortabla aplikaĵo.
Vi elektas, kie konservi viajn datumojn. Ili estas ĉifritaj sur la disko, kaj
provizantoj de sinkronigo ricevas nur ĉifritajn datumojn.

![Laborspaco de Nauterm](assets/screenshots/workspace.png)

> [!IMPORTANT]
> Nauterm estas aktive evoluigata. Eldonoj de la serio `0.x` povas ŝanĝi la
> formaton de agordoj aŭ konservitaj datumoj. Legu la eldonajn notojn antaŭ ol
> ĝisdatigi komputilon, de kiu vi dependas. La nuna prioritato estas plibonigi
> la ekzistantajn funkciojn.

## Du klientoj kun komuna kerno

Nauterm disponeblas kiel du labortablaj klientoj kun samaj funkcioj kaj komuna
kerno en Rust. La klientoj uzas malsamajn teknologiojn por la uzantinterfaco.

| Kliento | Uzantinterfaco | Eldona nomo |
| --- | --- | --- |
| **Nauterm** | Flutter, uzante la kernon en Rust per FFI | `Nauterm X.Y.Z` |
| **Nauterm RS** | Denaska Rust-kliento kun [GPUI](https://www.gpui.rs) | `Nauterm RS X.Y.Z` |

Ĉiu kliento konservas propran lokan datumbazon, agordojn, sistemajn
salutdatumojn kaj staton de la laborspaco. Ambaŭ uzas la saman formaton por
sinkronigo. Agordu la saman celon kaj ĉefŝlosilon en ambaŭ klientoj por
kunhavigi gastigantojn kaj aliajn rimedojn.

## Funkcioj

**Terminalo kaj konektoj**

- Lokaj ŝeloj kaj konektoj per SSH, Mosh, Telnet kaj seriaj pordoj.
- Langetoj, dividitaj paneloj kaj navigado laŭ laborspacoj.
- Adapta loka prognoza eĥo por SSH-konektoj kun granda latenteco.
- Kontrolo de gastigantaj ŝlosiloj per dosiero `known_hosts` administrata de Nauterm.
- Pasvortoj, privataj ŝlosiloj, atestiloj, sekurecaj ŝlosiloj FIDO2,
  reuzeblaj identecoj, prokuriloj kaj lanĉaj komandoj.
- Postkvantuma SSH: ŝlosilinterŝanĝo `mlkem768x25519` kaj `sntrup761x25519`,
  kaj hibridaj ŝlosiloj `MLDSA44-ED25519` kaj `MLDSA87-P384` kongruaj kun
  OpenSSH 10.7.
- Loka, fora kaj dinamika (SOCKS5) pordplusendo.
- Malfermo de ligiloj `ssh://`, `sftp://` kaj `telnet://` el aliaj aplikaĵoj.

**Dosieroj kaj ĉiutagaj taskoj**

- SFTP-foliumilo kun samtempaj transigoj en blokoj kaj eblo daŭrigi interrompitan transigon.
- Redaktado de foraj dosieroj per via preferata loka redaktilo.
- Importo de gastigantoj el CSV, OpenSSH, PuTTY, MobaXterm kaj SecureCRT.
- Pakaĵoj de kodfragmentoj kun amplekso komuna, grupa aŭ laŭ gastiganto.
- Serĉebla historio de la ŝelo kaj laŭvolaj ĉifritaj registradoj de la terminalo.
- Helaj kaj malhelaj terminalaj temoj kun agordeblaj tiparoj kaj koloroj.

**Ĉifrita sinkronigo kaj sekurkopioj**

- GitHub-deponejoj kaj privataj Gist-oj.
- Stokado kongrua kun S3 (Amazon S3, Cloudflare R2, Backblaze B2, Wasabi,
  DigitalOcean Spaces, MinIO kaj aliaj).
- WebDAV, Azure Blob Storage, Google Cloud Storage, Google Drive, OneDrive kaj Dropbox.
- Aŭtomata sinkronigo, kunfandaj strategioj, historio de versioj kaj loka
  sekurkopio antaŭ ĉiu sinkronigo.

**Laŭvola AI-asistanto (alfa)**

- Protokoloj de OpenAI, Anthropic, Google Gemini kaj Ollama.
- Konversacioj kun la kunteksto de la aktiva terminalo kaj preparado de komandoj.
- Vi kontrolas ĉiun proponitan komandon antaŭ ol sendi ĝin al terminalo.
- La asistanto aktiviĝas kiam vi agordas provizanton.

> [!NOTE]
> En oficialaj eldonoj, Google Drive kaj Google Cloud Storage uzas komunan
> projekton de Google OAuth. Ĝi atendas kontrolon kaj havas limon de 100 uzantoj.
> Post atingo de la limo, novaj uzantoj devos atendi la finon de la kontrolo
> por rajtigi iun el la du Google-opcioj. Aliaj provizantoj plu disponeblas.

<details>
<summary>Pliaj ekrankopioj</summary>

![Gastigantoj](assets/screenshots/hosts.png)
![Terminalo](assets/screenshots/terminal.png)
![SFTP](assets/screenshots/sftp.png)

</details>

## Instalado

| Platformo | Arkitekturoj | Pakaĵoj |
| --- | --- | --- |
| macOS | Apple Silicon, Intel | DMG, aplikaĵo en ZIP |
| Linux | x86_64, arm64 | AppImage (en `.tar.gz`), DEB, RPM |
| Windows | x86_64, arm64 | Instalilo, portebla ZIP |

Android, iOS kaj la reto ne estas subtenataj.

**Homebrew (macOS)**

```sh
brew install --cask korvect/nauterm/nauterm
```

Por ĝisdatigi, plu uzu `brew upgrade --cask nauterm`. Tiel la instalita versio
kongruos kun la versio de la cask-pakaĵo.

**Permana elŝuto**

Elŝutu la pakaĵon por via platformo kaj kliento ĉe
[GitHub Releases](https://github.com/korvect/nauterm/releases). Ĉiu eldono inkluzivas
`SHA256SUMS.txt` por kontroli la elŝutitajn dosierojn. La AppImage troviĝas en
arkivo `.tar.gz` por konservi la rajton ruli ĝin. Eltiru ĝin antaŭ ol ruli.

**Ĝisdatigoj**

La versioj por macOS ĝisdatiĝas per Sparkle. La klientoj por Windows kaj Linux
serĉas kongruajn pakaĵojn ĉe GitHub Releases kaj kontrolas ilian integrecon per
la publikigitaj kontrolsumoj.

## Unuaj paŝoj

1. Kreu lokan aŭ foran gastiganton.
2. Por SSH, enigu la adreson, la uzantnomon kaj aŭtentikigan metodon.
3. Kontrolu la fingrospuron de la servilo antaŭ ol fidi novan gastigantan ŝlosilon.
4. Malfermu terminalon, SFTP-seancon aŭ pordplusendon de tiu gastiganto.
5. Laŭvole agordu ĉifritan sinkronigon en **Agordoj → Sinkronigo kaj sekurkopioj**.

Por uzi Mosh, la fora gastiganto bezonas kongruan `mosh-server`. Telnet transsendas
datumojn sen ĉifrado. Uzu ĝin nur en fidindaj retoj aŭ tra sekura tunelo.

### Konektaj ligiloj

Ligiloj kiel `ssh://user@example.com:22`, `sftp://user@example.com/home/user` aŭ
`telnet://example.com:23` malfermas provizoran seancon kun la kutima aŭtentikigo
kaj kontrolo de la gastiganta ŝlosilo. Ili funkcias ankaŭ kiam Nauterm ankoraŭ
ne estas malfermita.

- SFTP-ligiloj povas enhavi foran dosierujon. Uzu procentkodigon por spacetoj
  kaj aliaj rezervitaj signoj.
- Pasvortoj inkluzivitaj en ligilo estas ignorataj. Demandoĉenoj kaj fragmentoj
  estas malakceptataj.
- En la ĝeneralaj agordoj vi povas kontroli, ĉu Nauterm estas la defaŭlta
  aplikaĵo por ĉiu URL-skemo, kaj ŝanĝi la elekton.
  En Windows tio malfermas la sistemajn agordojn de defaŭltaj aplikaĵoj.
- En Windows la instalilo registras la skemojn. En Linux ilin deklaras la
  labortabla dosiero.

## Privateco kaj sekureco

### Kiel viaj datumoj estas protektataj

- La loka SQLite-datumbazo estas ĉifrita per SQLCipher. Ĝia hazarda ŝlosilo
  konserviĝas en Keychain de macOS, Credential Manager de Windows aŭ Secret
  Service de Linux.
- Salutdatumoj por konektoj kaj sinkronigaj provizantoj konserviĝas en tiu
  ĉifrita datumbazo.
- Terminalaj registraĵoj estas ĉifrataj antaŭ skribo sur la diskon.
- Sinkronigaj datumoj estas ĉifritaj per hazarde generita datumŝlosilo
  (sinkroniga DEK). Via ĉefŝlosilo servas nur por ĉifri kaj malĉifri tiun
  datumŝlosilon kaj neniam estas konservata. Provizantoj ricevas nur ĉifritajn datumojn.

Kompromitita operaciumo povas aliri la datumojn de funkcianta kaj malŝlosita
aplikaĵo. Tenu ĝisdataj la operaciumon, la konservejon de salutdatumoj kaj la
servilojn.

Kiam vi raportas eraron, ne aldonu salutdatumojn, privatajn ŝlosilojn,
datumbazajn dosierojn aŭ krudajn terminalajn registraĵojn.

### Statistikoj pri uzado

Oficialaj eldonoj sendas tri lanĉajn eventojn al PostHog por kalkuli la unuajn
lanĉojn kaj la aktivajn instalaĵojn ĉiutage kaj ĉiusemajne:

- `first_open` estas sendata unufoje kun la horo de la unua lanĉo.
- `$screen` kaj `app_started` estas sendataj ĉe ĉiu lanĉo.

Ĉiu evento enhavas hazardan instalidentigilon generitan de Nauterm (po unu
por ĉiu kliento, sendependa de aparataro kaj kontoj), la operaciumon, la nomon
kaj identigilon de la aplikaĵo, la version, la kompilnumeron kaj la horon de la
evento. La eco `$app_namespace` distingas la du klientojn.

Nauterm neniam sendas gastigantojn, uzantnomojn, terminalan enhavon, komandojn,
dosierojn, salutdatumojn, sinkronigajn datumojn, AI-konversaciojn aŭ protokolojn.
GeoIP estas malŝaltita, do via IP-adreso ne estas uzata por dedukti vian lokon.
Versioj kompilitaj sen `NAUTERM_POSTHOG_API_KEY` sendas neniujn eventojn.

## Kompilado el la fontkodo

### Antaŭkondiĉoj

- Flutter `3.50.1` (Dart `3.14`).
- Rust `1.100.1` kun `rustfmt` kaj `clippy` (la versio estas fiksita en `rust-toolchain.toml`).
- Zig `0.17.1` por kompili la fiksitan version de `libghostty-vt 1.0.2`.
- Git, CMake kaj la denaskaj kompililoj kaj iloj por via labortabla platformo.

En Linux, instalu ankaŭ `pkg-config` kaj la evoluigajn pakaĵojn por D-Bus,
GTK 3, udev, X11 kaj Xi:

```sh
sudo apt install pkg-config libdbus-1-dev libgtk-3-dev libudev-dev libx11-dev libxi-dev
```

Nauterm RS bezonas kelkajn kromajn pakaĵojn en Linux. Vidu
[ĝian README](nauterm-rs/README.md#development).

### Rulado

```sh
git clone --recurse-submodules https://github.com/korvect/nauterm.git
cd nauterm
flutter pub get

make flutter-run   # Nauterm (Flutter)
make rs-run        # Nauterm RS
```

Por apartigi viajn provajn datumojn disde la kutimaj, agordu apartan
datumdosierujon por la kliento:

```sh
NAUTERM_DATA_DIR=/tmp/nauterm-test make flutter-run
NAUTERM_RS_DATA_DIR=/tmp/nauterm-rs-test make rs-run
```

Rulu `make help` por vidi ĉiujn celojn, inkluzive de pakado kaj generado de
bildsimboloj. [CONTRIBUTING.md](CONTRIBUTING.md) priskribas la laŭvolajn
kompilagordojn, ekzemple identigilojn de OAuth-klientoj, la testkomandojn
kaj la eldonan proceduron.

### Strukturo de la deponejo

| Vojo | Enhavo |
| --- | --- |
| `lib/` | Flutter-kliento: uzantinterfaco, agordoj, laborspaco, terminalo kaj FFI-ligiloj |
| `nauterm-rs/` | Nauterm RS, la GPUI-kliento ([README](nauterm-rs/README.md)) |
| `native/nauterm_core/` | Komuna kerno en Rust: stokado, kriptografio, terminalo, SSH, seriaj pordoj, sinkronigo kaj transigoj |
| `assets/` | Tradukoj, temoj, bildsimboloj, antaŭagordoj kaj avizoj pri triaj projektoj |
| `macos/`, `linux/`, `windows/` | Flutter-lanĉiloj kaj kompilintegriĝo por ĉiu platformo |
| `scripts/` | Skriptoj por evoluigo, generado de rimedoj, pakado kaj kontinua integriĝo |
| `third_party/` | Inkluzivita fontkodo de triaj projektoj kaj kontrolitaj denaskaj kompilaĵoj |
| `test/`, `test_integration/` | Unuotestoj kaj fenestraĵaj testoj de Flutter, kaj plurplatformaj integriĝaj testoj |

## Evoluplano

- [ ] Unuigita registro de kapabloj, alirebla per MCP por eksteraj agentoj kaj
  la enkonstruita AI-asistanto.

## Kontribuado

Ni bonvenigas erarraportojn kaj proponojn pri ŝanĝoj kun klara amplekso,
precipe pri ĝusta funkciado, uzeblo, alirebleco, rendimento, fidindeco,
sekureco, platforma subteno, tradukoj, testoj aŭ dokumentaro.

Ni taksas novajn funkciojn laŭ ilia longdaŭra bontenada kosto. Pli vastaj
proponoj povas atendi dum ni stabiligas ekzistantajn funkciojn. Antaŭ ol
proponi ŝanĝojn, serĉu en la [problemolisto](https://github.com/korvect/nauterm/issues)
kaj legu [CONTRIBUTING.md](CONTRIBUTING.md).

## Dankoj

Nauterm uzas la jenajn malfermfontajn projektojn:

- [alacritty_terminal](https://github.com/alacritty/alacritty) kaj
  [libghostty-vt](https://github.com/ghostty-org/ghostty) — terminala emulado.
- [Russh](https://github.com/warp-tech/russh) kaj
  [russh-sftp](https://github.com/AspectUnk/russh-sftp) — SSH kaj SFTP en Rust.
- [rusqlite](https://github.com/rusqlite/rusqlite) — SQLite kaj SQLCipher.
- [keyring-rs](https://github.com/hwchen/keyring-rs) — konservejo de sistemaj salutdatumoj.
- [Apache OpenDAL](https://github.com/apache/opendal) — aliro al nuba stokado.
- [GPUI](https://www.gpui.rs) — kadro de la uzantinterfaco de Nauterm RS.
- [NativeAPI](https://github.com/libnativeapi/nativeapi-flutter),
  [lucide_icons_flutter](https://github.com/vqh2602/lucide-flutter-main) kaj
  [flutter_markdown_plus](https://github.com/foresightmobile/flutter_markdown_plus)
  — labortabla integriĝo, bildsimboloj kaj Markdown por Flutter.

Dankon al la prizorgantoj kaj kontribuantoj de tiuj projektoj.

## Permesilo

Nauterm estas eldonata laŭ la
[MIT License with Commons Clause License Condition v1.0](LICENSE).

Vi rajtas uzi, studi, modifi kaj redistribui la fontkodon. La permesilo malpermesas
vendi produkton aŭ servon, kies valoro devenas grandparte de Nauterm. Ĝi estas
**permesilo kun disponebla fontkodo, sen aprobo de OSI kiel malfermfonta
permesilo**. Legu la tutan permesilon antaŭ ol redistribui Nauterm aŭ uzi ĝin
komerce.
