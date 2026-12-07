# Servidor corporativo y claves API

Requiem se integra con `KMS-SpringBoot` mediante identidades corporativas y claves API revocables. La aplicación Flutter no contiene una contraseña compartida, no usa `.env` y no persiste la clave proporcionada por el operador.

## Preparación del servidor

1. Despliega Spring con MySQL.
2. Publica el dashboard por HTTPS y mapea `1688/TCP` al puerto `80` del contenedor Spring.
3. En el primer acceso, abre `/setup` y crea el administrador propietario.
4. Desde **Usuarios y API**, registra empleados o administradores.
5. Emite una clave API para el usuario que utilizará Requiem y cópiala inmediatamente; sólo se muestra una vez.

La clave tiene el formato `rq_<id>_<secreto>`. Requiem extrae el identificador por sus separadores, sin depender de una longitud hexadecimal fija, para mantener compatibilidad con claves emitidas por distintas versiones del servidor. Spring almacena su SHA-256 y nunca puede recuperar el texto original. Deshabilitar el usuario o revocar la clave bloquea nuevas autorizaciones.

## Uso desde Requiem

En **Tools → Activación** introduce:

- Endpoint KMS: el valor que muestra o copia el panel Spring, como `kms.empresa.com:1688`. Requiem no incluye un dominio ni puerto corporativo fijos; admite `host`, `host:puerto` o una URL y utiliza ambos valores en todo el flujo.
- Clave API de Requiem: la credencial emitida en el panel Spring.

Requiem solicita un `nonce`, calcula localmente `HMAC-SHA256(nonce, SHA-256(clave API))` y envía únicamente el identificador público y la prueba. El servidor habilita temporalmente la IP solicitante. La renovación automática es opcional: almacena la clave cifrada con DPAPI `LocalMachine` en un directorio limitado a `SYSTEM` y Administradores, y una tarea cada 7 días la descifra únicamente en memoria para repetir la autorización HMAC antes de renovar Windows u Office.

## Puertos

| Puerto | Exposición | Función |
|---|---|---|
| `443/TCP` | Público mediante proxy HTTPS | Dashboard administrativo |
| `1688/TCP` | Público directo, sin proxy HTTP | Autorización de Requiem y protocolo KMS |
| `3306/TCP` | Privado | MySQL |
| `8081/TCP` | Sólo dentro del contenedor Spring | Backend web interno |

Los equipos que comparten una IP pública también comparten la ventana temporal autorizada. El host de `1688` no debe utilizar el proxy HTTP normal de Cloudflare.

