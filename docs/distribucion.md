# Distribución de Requiem

El workflow usa Flutter 3.50.0 y Dart 3.14 o posteriores. Este mínimo es
necesario para `material_ui`, `cupertino_ui` y la API nativa de
`window_manager` 0.7.

El workflow `.github/workflows/distribution.yml` construye las tres variantes oficiales de Requiem mediante una ejecución manual desde **GitHub Actions > Build Requiem Distribution > Run workflow**:

- `Requiem-Tools-Setup-vX.Y.Z.exe`: instalador de Windows generado con Inno Setup.
- `Requiem-Tools-Portable-vX.Y.Z.zip`: bundle portable de Flutter para Windows, incluyendo el ejecutable, las DLL y la carpeta `data` que necesita para funcionar.
- `Requiem-Installer-ISO-vX.Y.Z.iso`: medio Live híbrido BIOS/UEFI para desplegar imágenes WIM/SWM.
- `SHA256SUMS.txt`: sumas de integridad de todos los archivos publicados.

El instalador y el ZIP portable incluyen `requiem-build-info.json`, que registra la versión, número de compilación, commit, rama, ejecución de Actions, estado limpio o modificado, fecha UTC y SHA-256 del ejecutable. Este archivo permite comprobar exactamente qué código contiene un paquete instalado o descargado.

Los dos paquetes de Windows incluyen también `tools/xorriso` y `tools/wimlib`. Estas utilidades permiten que **ISO y Puente** genere una ISO con WIM integrado y prepare una transmisión WIM pipable sin exigir instalaciones externas en el equipo del usuario.

Antes de compilar, el workflow ejecuta `flutter analyze --no-fatal-infos` y `flutter test`. El job de validación instala previamente `pkg-config` y los encabezados de GTK 3, X11 y Xi requeridos por los hooks nativos de `cnativeapi`; además comprueba con `pkg-config` que los tres módulos estén disponibles antes de resolver y probar el proyecto. Los errores y advertencias bloquean la distribución; los avisos puramente informativos se conservan en el log sin impedir el empaquetado. El smoke test valida la pantalla inicial sin depender del texto específico de Windows o Linux, por lo que produce el mismo resultado en runners Ubuntu y equipos Windows.

La versión se obtiene exclusivamente de la clave `version:` de `pubspec.yaml`. Para `version: 1.0.1+2`, los nombres públicos y el tag usan `1.0.1`, mientras que Flutter e Inno Setup conservan `2` como número de compilación. Una distribución nueva debe incrementar también `X.Y.Z`: cambiar únicamente `+N` reutiliza el mismo tag, URL y nombre de archivo, lo que puede hacer que un navegador, proxy o endpoint conserve el paquete anterior.

## Lanzamiento manual

1. Actualizar `version:` en `pubspec.yaml` —incluyendo una nueva versión pública `X.Y.Z`— y enviar el cambio. El archivo del workflow debe existir en la rama predeterminada para que GitHub muestre **Run workflow**; desde ese botón debe elegirse la rama que contiene los cambios que se distribuirán.
2. Abrir la pestaña **Actions** y ejecutar **Build Requiem Distribution**.
3. Mantener activa la opción `create_draft_release` para crear `vX.Y.Z` como Release en borrador o actualizar sus archivos si el tag ya existe.
4. Revisar notas y archivos en GitHub Releases y publicar manualmente cuando estén listos.

Si el workflow se repite para la misma versión, reemplaza mediante `--clobber` los artefactos que tengan el mismo nombre tanto en Releases en borrador como ya publicados. El estado del Release no cambia: un borrador continúa como borrador y uno publicado permanece publicado. Si el tag todavía no existe, crea un Release en borrador. El job de publicación pasa `github.repository` explícitamente a GitHub CLI, por lo que no depende de un checkout ni de la presencia local de un directorio `.git`.

## Compilación local del instalador

Inno Setup invoca `inno/get_pubspec_version.ps1` durante la compilación; no mantiene una versión fija ni usa un valor de respaldo. Para compilar Flutter Windows y el instalador con la misma versión:

```powershell
.\inno\build_installer.ps1
```

Para reutilizar un bundle Windows ya compilado:

```powershell
.\inno\build_installer.ps1 -SkipFlutterBuild
```

Cuando se utiliza `-SkipFlutterBuild`, la carpeta `build/windows/x64/runner/Release/tools` debe existir si se desea producir un instalador con las funciones de empaquetado y puente. En GitHub Actions estas herramientas se descargan, verifican y agregan automáticamente antes de construir el portable y el instalador.

`build_installer.ps1` crea o actualiza `requiem-build-info.json` cuando se compila localmente. Con `-SkipFlutterBuild`, también verifica que el manifiesto corresponda a la versión y al hash del ejecutable existente antes de invocar Inno Setup.
