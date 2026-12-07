# Requiem Installer — Documentación Técnica

Bienvenido a la documentación técnica oficial de **Requiem Installer**.

## Índice de Documentos

| Documento | Descripción |
|---|---|
| [distribucion.md](./distribucion.md) | Workflow manual, artefactos Windows/ISO y publicación de Releases en borrador |
| [medios_y_puente_ipv4.md](./medios_y_puente_ipv4.md) | ISO simple, empaquetado WIM, captura VSS directa a ISO y puente IPv4 |
| [arquitectura.md](./arquitectura.md) | Estructura general del proyecto, flujos de despliegue en Linux y arquitectura del pipeline |
| [servidor_corporativo.md](./servidor_corporativo.md) | Usuarios Spring, claves API, HMAC y puertos de la integración corporativa |
| [lenguajes_y_servicios.md](./lenguajes_y_servicios.md) | Catálogos oficiales, instalaciones paralelas y selección mediante PATH |
| [instalacion_windows_desde_linux.md](./instalacion_windows_desde_linux.md) | Especificación técnica del despliegue WIM sin WinPE, BCD y Bootloader |
| [diagnostico_errores.md](./diagnostico_errores.md) | Diagnóstico de errores conocidos de arranque, firmware e imágenes |
| [fix_etfsboot.md](./fix_etfsboot.md) | Histórico de correcciones del pipeline |

---

## Modos de Operación

### 💿 Modo ISO (Linux Live ISO)
* **Entorno**: Debian Bookworm Live x86_64 con gestor gráfico Openbox en pantalla completa.
* **Función**: Despliegue directo de archivos `install.wim` o `install.swm` a particiones NTFS desmontadas usando `wimlib-imagex`.
* **Bootloader**: Construcción autónoma de almacenes BCD (UEFI/BIOS), registro NVRAM vía `efibootmgr` y sectores MBR/VBR con `ms-sys`.
* **Caché de Compilación**: Pipeline optimizado en `linux_live_iso/build_iso.sh` con caché de 4 niveles en `.build_cache`.

### 🛠️ Modo Tools (Desktop Tools)
* **Entorno**: Windows, Linux y macOS, respetando la arquitectura disponible del sistema.
* **Programas**: Catálogo adaptado a cada plataforma mediante Winget (Windows), Flatpak (Linux) y Homebrew (macOS). Las aplicaciones sin paquete validado para el sistema actual no se muestran.
* **Lenguajes**: Versiones paralelas dentro del almacén privado del usuario de Requiem, con selección explícita de la versión principal mediante `PATH`.
* **Funciones exclusivas de Windows**: Activación KMS, Microsoft Office, personalización OEM, descarga/generación de ISO de Windows y servidor Puente IPv4. Estas secciones no se muestran en Linux ni macOS.
* **Actualización automática**: Al iniciar, `UpdateGate` consulta `https://joss.red/api/version/requiem`. Si hay una versión más nueva, bloquea la UI con un overlay hasta que el usuario descargue la actualización.
