# Lenguajes y servicios locales

El Centro de Lenguajes obtiene versiones en tiempo real desde los catálogos de PHP para Windows, Python.org, Eclipse Adoptium, Node.js, Microsoft .NET, Go, Rust, RubyInstaller, Deno, Bun, Zig, LLVM, PowerShell, MySQL, PostgreSQL y MariaDB. Las versiones no están codificadas en una lista fija; si un proveedor no responde, Winget funciona como respaldo cuando dispone de metadatos válidos.

## Instalaciones paralelas

- PHP y Python derivan la familia de paquete desde la versión oficial seleccionada.
- Java instala familias separadas de Eclipse Temurin.
- Node.js utiliza NVM for Windows.
- Rust utiliza Rustup.
- Go utiliza los wrappers oficiales `golang.org/dl`.
- Los SDK de .NET conviven lado a lado.
- PostgreSQL usa paquetes separados por versión mayor.
- Ruby usa familias RubyInstaller con DevKit por versión menor.
- Deno, Bun, Zig, LLVM y PowerShell conservan las versiones publicadas por sus proyectos y se instalan por identificador exacto de Winget.

Por ejemplo, PHP 8.5, 8.0 y 7.4 pueden conservarse simultáneamente. Instalar o seleccionar una versión nueva no elimina las anteriores.

## Almacenamiento administrado

Los runtimes administrados por Requiem se separan por lenguaje, versión, sistema operativo y arquitectura:

```text
<raíz>/php/8.5.1/windows-x64/php.exe
<raíz>/php/8.5.1/macos-arm64/...
```

La raíz depende del sistema:

- Windows: `%LOCALAPPDATA%\Requiem\runtimes`.
- Linux: `$XDG_DATA_HOME/requiem/runtimes` o `~/.local/share/requiem/runtimes`.
- macOS: `~/Library/Application Support/Requiem/runtimes`.

PHP en Windows ya utiliza este flujo: consulta el catálogo oficial, elige el ZIP NTS de la arquitectura actual, comprueba el SHA-256 publicado, extrae el runtime en la raíz administrada, ejecuta `php --version` y sólo entonces lo ofrece como principal en `PATH`. Winget no decide la ubicación de PHP; se usa únicamente para instalar Microsoft Visual C++ Runtime cuando falta, porque ese componente es una dependencia del sistema.

Las instalaciones anteriores realizadas por Winget o por terceros siguen detectándose y pueden migrarse cuando el runtime es autocontenido. Para el resto de lenguajes, Requiem descarga un binario de `mise` correspondiente al sistema y arquitectura, valida el SHA-256 publicado por su release oficial y fija `MISE_DATA_DIR`/`MISE_INSTALL_STORE_DIR` dentro de la raíz administrada. Winget, Homebrew o el gestor global de la distribución no determinan la ubicación de esos runtimes.

## Compatibilidad de plataforma y arquitectura

El catálogo distingue `windows`, `linux` y `macos`, así como `x64`, `x86`, `arm64` y `arm`. Nunca descarga un binario destinado a otra combinación. Que Flutter pueda compilar para los tres escritorios no implica que todos los proveedores publiquen todos los binarios: cada runtime debe declarar sus objetivos reales.

PHP usa su ZIP oficial en Windows x64 y x86, que son las arquitecturas para las que PHP publica binarios oficiales. En Linux y macOS, PHP y los demás lenguajes usan el backend administrado de `mise` para x64 y ARM64. Si el proveedor no publica un artefacto para la combinación actual, Requiem lo rechaza en lugar de descargar uno de otra arquitectura. La selección principal actualiza el `PATH` del usuario (`.profile` en Linux, `.zprofile` en macOS y variables de usuario en Windows) y `JAVA_HOME` cuando corresponde.

## Límites por sistema

- **Programas, Lenguajes y sus herramientas**: Windows, Linux y macOS. Programas usa Winget en Windows, Flatpak por usuario en Linux y Homebrew en macOS; sólo se muestran paquetes con un identificador validado para la plataforma actual.
- **Herramientas de clonado ISO y Puente del escritorio**: sólo Windows. En Linux y macOS estas entradas no aparecen en la navegación. El instalador autónomo de la ISO Live es un modo separado y se conserva al detectar `/run/live`.
- **Activación KMS y Microsoft Office**: sólo Windows. Además de ocultarse en otros sistemas, sus acciones conservan una comprobación defensiva de plataforma.

## Versión principal y PATH

Al activar **Usar como predeterminado**, Requiem localiza el binario instalado y coloca su directorio al inicio del `PATH` del usuario. También mantiene `REQUIEM_<RUNTIME>_HOME` para retirar limpiamente la selección anterior. En Windows se actualizan además bloques identificables en los perfiles de Git Bash, Windows PowerShell y PowerShell 7, junto con un `AutoRun` por runtime para CMD. Esto evita que una instalación antigua presente en el `PATH` de máquina gane prioridad sobre el `PATH` del usuario.

- Java actualiza además `JAVA_HOME`.
- Node delega la selección en `nvm use`.
- Rust utiliza `rustup default`.
- Go crea un shim en `%LOCALAPPDATA%\Requiem\shims\go`.
- .NET escribe `global.json` en el perfil del usuario y conserva una copia `.requiem.bak` del archivo anterior.

Los cambios de `PATH` se observan en terminales nuevas. Para servidores MySQL, PostgreSQL o MariaDB, elegir la versión principal selecciona las herramientas cliente; ejecutar varias instancias servidor simultáneas requiere puertos y directorios de datos distintos.

## Detección de instalaciones existentes

Al expandir una tarjeta, Requiem busca las versiones ya instaladas en paralelo con la consulta del catálogo. La detección combina el comando activo en `PATH`, ubicaciones convencionales, paquetes de Winget, el registro de desinstalación de Windows y los directorios de NVM, Rustup, Python Launcher y los SDK de .NET.

Cada resultado muestra la versión validada ejecutando el binario, su ruta completa y el origen de la detección. La instalación activa se marca como **EN PATH**. El botón de actualización repite la búsqueda y cada ruta puede copiarse desde la interfaz. Esta búsqueda se realiza bajo demanda para no retrasar la apertura de la sección.

### Actualización de versiones

Todas las instalaciones de la categoría Lenguajes muestran **Actualizar versión** cuando el catálogo publica una versión posterior. Para no alterar el flujo existente, la estrategia depende del origen:

- En runtimes generales, Requiem instala la versión nueva en el almacén administrado, conserva intacta la instalación anterior y cambia el `PATH` únicamente si la versión actual era la principal.
- En instalaciones PHP integradas con XAMPP, Laragon o Wamp, donde Apache depende de una ruta fija, puede actualizar en esa misma ubicación. Descarga el ZIP oficial **Thread Safe**, valida su SHA-256 y el binario preparado, conserva `php.ini` y los archivos locales de Composer, renombra la carpeta anterior como respaldo y coloca la nueva versión exactamente en la ruta original.

Apache debe estar detenido para liberar las DLL. Si la sustitución o la verificación final falla, Requiem devuelve automáticamente el respaldo a la ruta original. El respaldo sólo se conserva después de una actualización correcta para permitir una recuperación manual; Requiem no reutiliza extensiones binarias compiladas para la versión anterior.

La detección mantiene una caché breve de dos minutos y limita la exploración a comandos, rutas conocidas y niveles concretos de cada paquete. Antes de consultar una versión comprueba que el archivo se llame exactamente como el runtime esperado; una entrada de registro como el desinstalador de Composer nunca se ejecuta como si fuera `php.exe`.

Desde el menú de una instalación se puede:

- Colocarla primero en el `PATH` y actualizar variables como `JAVA_HOME`.
- Copiarla a `%LOCALAPPDATA%\Requiem\runtimes\<runtime>\<version>` y convertir la copia en principal, conservando el original.
- Mover una instalación compatible a la Papelera después de confirmar la ruta exacta.

La migración y eliminación directa se restringen a runtimes autocontenidos como PHP, Python, Java y Node.js. Las bases de datos y herramientas con directorios compartidos deben desinstalarse desde su gestor original para no eliminar datos, servicios u otras versiones por accidente.

## Herramientas por ecosistema

La categoría **Herramientas** ofrece un catálogo filtrable por ecosistema y sólo detecta el grupo visible. Incluye:

- PHP: Composer, Laravel Installer, PHPUnit y PHPStan.
- Python: pipx, Poetry, uv y Ruff.
- Java: Maven, Gradle y Ant.
- Node.js: pnpm, Yarn, TypeScript y ESLint.
- .NET: EF Core Tools y `dotnet format`.
- Go: Delve, golangci-lint y Air.
- Rust: cargo-edit, cargo-watch y cargo-audit.
- Ruby: Bundler, Rails y RuboCop.
- Deno, Bun y Zig: deployctl, Biome y ZLS.
- C/C++: CMake, Ninja y Conan.
- PowerShell: PSScriptAnalyzer y Pester.
- MySQL, PostgreSQL y MariaDB: shells, clientes y utilidades de respaldo correspondientes.

Cada herramienta se instala con el gestor natural de su ecosistema (`composer`, `pip`, `npm`, `dotnet tool`, `go install`, `cargo`, `gem`, Deno, Bun, PowerShellGet o Winget). Composer conserva el flujo reforzado: instalador oficial de `getcomposer.org`, validación SHA-384 y ubicación administrada en `%LOCALAPPDATA%\Requiem\tools\composer`. La interfaz muestra versión y ruta cuando la herramienta ya está disponible.

## Instalación segura

Requiem vuelve a comprobar el paquete después de instalarlo. La detección utiliza identificadores exactos de Winget o nombres normalizados completos para evitar que herramientas parecidas produzcan falsos positivos.

