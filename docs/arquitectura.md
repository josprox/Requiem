# Requiem Installer — Arquitectura del Sistema

## Visión General

**Requiem Installer** es un instalador multi-plataforma desarrollado en **Flutter Desktop** diseñado para operar en dos entornos principales:

1. **Modo ISO (Linux Live ISO Installer)**: Un entorno autónomo basado en Debian Bookworm Live que despliega sistemas operativos Windows a partir de imágenes `.wim`/`.swm` directamente sobre NTFS desmontado, construyendo el almacén BCD y configurando los registros de arranque sin requerir Microsoft WinPE.
2. **Modo Tools (Desktop Tools)**: Una herramienta post-instalación multiplataforma para Programas y Lenguajes (Winget en Windows, Flatpak en Linux y Homebrew en macOS). Las funciones de activación KMS, Microsoft Office y las herramientas de clonado ISO/Puente del escritorio permanecen exclusivamente en Windows. El entorno Linux Live se detecta por `/run/live` y abre el Modo ISO en vez de Tools.

---

## Arquitectura de Componentes (Dart / Flutter)

La interfaz usa `material_ui` para los componentes Material actuales y
`cupertino_ui` para las localizaciones Cupertino. `window_manager` 0.7 se
consume mediante su API nativa `WindowManager.instance`, evitando la capa
legacy retirada de la exportación principal. Los selectores de destino ISO
usan el flujo estático de `file_picker` 13 y una escritura vacía por streaming
para obtener la URI local sin cargar ni duplicar imágenes grandes en memoria.

```text
lib/
├── main.dart                               # Entry point y selección de modo
├── core/
│   └── theme.dart                          # Tema oscuro responsivo (glassmorphism)
├── models/                                 # Definiciones de modelos de datos
│   └── disk_model.dart                     # Estructuras para discos y particiones
├── services/
│   ├── main_controller.dart                # Controlador central de estado (Provider)
│   ├── process_service.dart                # Ejecución asíncrona y streaming de procesos
│   ├── disk_service.dart                   # Particionado GPT/MBR y formateo
│   ├── deployment_service.dart             # Orquestador del flujo de aplicación de WIM
│   ├── iso_packaging_service.dart           # Descarga ISO base e inserta payload WIM
│   ├── live_capture_iso_service.dart         # VSS → WIM pipable anexado directamente al ISO
│   ├── bridge_server_service.dart           # Prepara y publica WIM pipable por IPv4
│   ├── bridge_discovery_service.dart        # Descubrimiento UDP y validación del puente
│   ├── registry_service.dart               # Modificación offline de registros binarios
│   └── deployment/
│       ├── deployment_provider.dart        # Interfaz abstracta de despliegue
│       ├── linux_deployment_provider.dart  # Implementación nativa para entorno Linux Live
│       └── windows_deployment_provider.dart# Implementación utilitaria para Windows
└── ui/
    ├── screens/                            # Pantallas de la aplicación
    └── widgets/                            # Componentes visuales reutilizables
```

---

## Flujo Técnico del Modo ISO (Linux Live Deployment)

```text
1. Inicio del Live ISO
   └── Debian Bookworm Kernel → Systemd → Xorg + Openbox → Requiem Installer UI

2. Selección de Imagen y Disco
   ├── Payload integrado: detección de /requiem/payload/install.wim → selección directa de disco
   ├── Captura integrada: stream.json → rango crudo del medio → selección directa de disco
   ├── ISO simple: WIM/SWM local o puente IPv4 descubierto/manual
   └── Selección de Unidad Física → Esquema (GPT/UEFI o MBR/BIOS)

3. Particionado y Formateo
   └── parted / sgdisk / sfdisk → mkfs.vfat (ESP) + mkfs.ntfs (Windows)

4. Aplicación de Imagen WIM/SWM (Directo al Bloque)
   ├── Local/integrado: wimlib-imagex apply install.wim 1 /dev/DESTINO_WINDOWS
   ├── Captura VSS: dd skip/count desde el medio → stdin de wimlib → volumen NTFS
   └── Puente: HTTP → stdin de wimlib-imagex → /dev/DESTINO_WINDOWS, sin WIM temporal

5. Sincronización y Montaje
   └── sync → blockdev --flushbufs → Mount /mnt/windows y /mnt/efi

6. Reconstrucción del Bootloader de Windows
   ├── UEFI: BCD-SYS / patch_bcd.py (create_minimal_bcd) → efibootmgr NVRAM → EFI/BOOT/BOOTX64.EFI
   └── BIOS: ms-sys (-7 MBR + VBR NT6+) → patch_bcd.py (--sync-mbr-signature)

7. Inyección de Registro Offline
   ├── Controladores de Almacenamiento: Start = 0 (stornvme, iaStorVD, iaStorA, nvme, vmd, storahci)
   └── Marca OEM: Información del fabricante, modelo y logotipo

8. Cierre Limpio
   └── sync → blockdev --flushbufs → Desmontaje de /mnt/windows y /mnt/efi → Reinicio
```

---

## Flujo del Pipeline de Compilación (`linux_live_iso/build_iso.sh`)

El pipeline de compilación de la ISO incluye un sistema de almacenamiento en caché de 4 niveles (`.build_cache`):

1. **Host Tool Verification**: Comprueba e instala herramientas requeridas (`debootstrap`, `squashfs-tools`, `xorriso`, `grub-mkrescue`).
2. **Debootstrap Base Cache**: Extrae `debootstrap_bookworm_base.tar.xz` si existe, o genera el archivo para futuros builds.
3. **Tool Binaries Cache**: Reutiliza binarios precompilados de `xorriso-1.5.6`, `ms-sys` y el repositorio `BCD-SYS`.
4. **APT Cache**: Monta `/var/cache/apt/archives` dentro del chroot para evitar re-descargar paquetes Debian.
5. **Incremental Flutter Build**: Sincroniza el código fuente manteniendo `.dart_tool` para compilar solo los cambios en segundos.
6. **SquashFS & ISO Creation**: Empaqueta el chroot con `mksquashfs` y genera la ISO híbrida UEFI+BIOS mediante `grub-mkrescue` con el menú GRUB unificado.

---

## Autorización corporativa KMS

El Modo Tools recibe una clave API con formato `rq_<id>_<secreto>` emitida por el panel Spring para un usuario corporativo activo. Requiem mantiene la clave sólo en memoria durante la sesión y no la persiste.

1. Requiem solicita al servidor un `nonce` aleatorio de un solo uso.
2. Calcula `HMAC-SHA256(nonce, SHA-256(clave API))` localmente.
3. Envía únicamente el identificador público, el `nonce` y la prueba HMAC.
4. El servidor localiza el hash de la clave, comprueba que tanto la credencial como el usuario sigan activos y autoriza temporalmente la IP.

La clave completa nunca se transmite. El campo de servidor acepta `host`, `host:puerto` o una URL y propaga el puerto a la autorización y a la configuración KMS de Windows y Office; no existe un host corporativo codificado en Requiem. Si el usuario habilita la renovación segura, Requiem cifra la clave con DPAPI `LocalMachine`, restringe el directorio a `SYSTEM` y Administradores y registra una tarea elevada cada 7 días. La tarea descifra la credencial sólo en memoria, repite el reto HMAC, limpia los bytes sensibles y renueva únicamente los productos seleccionados. Los procesos PowerShell elevados y programados usan `WindowStyle Hidden`; sólo el aviso UAC obligatorio permanece visible durante la configuración inicial.

---

## Catálogo dinámico de lenguajes

`RuntimeCatalogService` consulta metadatos de versión en los endpoints oficiales de cada proveedor (PHP para Windows, Python.org, Adoptium, Node.js, Microsoft .NET, Go, Rust, RubyInstaller, Deno, Bun, Zig, LLVM, PowerShell, MySQL, PostgreSQL y MariaDB). No existe una matriz de versiones fija en el código. Si un proveedor no responde, `PostInstallService` puede recurrir al catálogo de Winget sin inventar versiones.

Las familias de paquetes versionadas permiten mantener, por ejemplo, PHP 8.5, 8.0 y 7.4 en paralelo. Node.js delega las instalaciones paralelas en NVM for Windows y Rust en Rustup. Al marcar **Usar como predeterminado**, Requiem localiza el binario instalado, guarda su ruta en `REQUIEM_<RUNTIME>_HOME` y la coloca al inicio del `PATH` del usuario; Java también actualiza `JAVA_HOME`. Cambiar la versión principal no desinstala las demás.

La interfaz no consulta todos esos proveedores al abrir la sección. Cada catálogo se carga únicamente cuando el usuario expande su tarjeta y se conserva en memoria durante 15 minutos; el botón de actualización invalida esa entrada. El fondo evita filtros de desenfoque a pantalla completa y la consola inicia contraída, se abre automáticamente al ejecutar una tarea y puede volver a plegarse. Estas decisiones reducen trabajo de red, composición gráfica y espacio ocupado sin ocultar el progreso.

En esa misma expansión, `PostInstallService.detectRuntimeInstallations` inspecciona `PATH`, rutas conocidas, paquetes Winget, claves de desinstalación y gestores de versiones. Valida cada candidato invocando el ejecutable, devuelve versión, ubicación, fuente y estado principal, y trata `dotnet --list-sdks` como catálogo local para representar correctamente los SDK instalados en paralelo.

La exploración exige que el nombre del binario coincida con el runtime antes de ejecutarlo, limita la profundidad de paquetes Winget y no recorre árboles completos del registro. Los resultados se almacenan dos minutos. Las operaciones de administración escriben la selección principal en `REQUIEM_<RUNTIME>_HOME`, migran mediante copia a `%LOCALAPPDATA%\Requiem\runtimes` y sólo envían a la Papelera raíces validadas dentro de ubicaciones permitidas.

Composer utiliza el instalador oficial de `getcomposer.org`, comprueba su firma SHA-384 dinámica publicada en `composer.github.io/installer.sig` y genera un lanzador administrado ligado al PHP seleccionado. Laravel Installer, PHPUnit y PHPStan se instalan después mediante ese Composer, sin invocar instaladores registrados de terceros.

`ecosystemTools` es un catálogo declarativo que asocia cada runtime con sus CLIs. `EcosystemToolsPanel` mantiene estados de carga independientes por ecosistema, por lo que cambiar entre PHP, Java u otro grupo no espera al anterior. `PostInstallService` detecta ejecutables directamente en `PATH` y rutas conocidas, sin abrir un PowerShell ni ejecutar `--version` por cada herramienta, y conserva resultados positivos y negativos durante 15 minutos. Sólo los módulos de PowerShell requieren consultar su gestor. `PostInstallService.installEcosystemTool` enruta la instalación al gestor correspondiente y mantiene Composer como un caso reforzado. De esta forma se pueden ampliar lenguajes y herramientas sin duplicar paneles ni cargar decenas de procesos al entrar en la vista.

`RuntimePlatformInfo` obtiene el sistema y la ABI real mediante `dart:io` y `dart:ffi`. `runtime_storage_service.dart` deriva una raíz por usuario y una carpeta `<runtime>/<versión>/<os>-<arquitectura>` usando semántica de rutas propia del sistema objetivo. Los helpers de administración aceptan además una plataforma explícita para las pruebas y reconocen rutas Windows por su formato, de modo que el runner Ubuntu puede validar actualización, eliminación y raíces Windows sin reinterpretar `C:\\...` como una ruta POSIX.

Los instaladores administrados no delegan la ubicación final al gestor del sistema. PHP para Windows usa `RuntimeCatalogService.archiveFor` para resolver el ZIP NTS x86/x64 y su SHA-256 desde el JSON oficial. Los demás lenguajes usan un binario oficial de `mise` seleccionado por OS/ABI y validado con el `digest` SHA-256 de GitHub Releases. Requiem le inyecta directorios de datos e instalaciones bajo su propia raíz y registra metadatos locales para detectar cada versión sin recorrer el disco.

`ProgramPackageService` desacopla Programas de Winget. Resuelve un `ProgramPackageTarget` según el sistema, instala con Winget, Homebrew o Flatpak por usuario y verifica el paquete con el mismo proveedor. El panel filtra los elementos no disponibles en la plataforma actual. `PostInstallScreen` mantiene índices estables, pero sólo expone Programas y Lenguajes fuera de Windows; KMS, Office, ISO y Puente permanecen ocultos y protegidos también en sus manejadores.
