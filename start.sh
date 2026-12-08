#!/usr/bin/env bash
set -e

PORT="${PORT:-10000}"

# Enviar logs de Laravel a stderr para verlos en la consola de Render
export LOG_CHANNEL="${LOG_CHANNEL:-stderr}"

# Configurar APP_URL y SESSION_DOMAIN dinámicamente en Render si no se definieron manualmente
if [ -z "${APP_URL:-}" ] && [ -n "${RENDER_EXTERNAL_URL:-}" ]; then
    export APP_URL="${RENDER_EXTERNAL_URL}"
fi
if [ -z "${SESSION_DOMAIN:-}" ] && [ -n "${RENDER_EXTERNAL_HOSTNAME:-}" ]; then
    export SESSION_DOMAIN="${RENDER_EXTERNAL_HOSTNAME}"
fi

# Normalizar APP_KEY para AES-256-CBC (32 bytes) si Render generó un valor sin prefijo base64:
export APP_KEY="$(php -r '$k = getenv("APP_KEY") ?: ""; if ($k === "") { echo "base64:" . base64_encode(random_bytes(32)); } elseif (!str_starts_with($k, "base64:") && strlen($k) !== 32) { echo "base64:" . base64_encode(hash("sha256", $k, true)); } else { echo $k; }')"

# Ajustar puerto dinámico de Render en Apache
sed -i "s/80/${PORT}/g" /etc/apache2/ports.conf /etc/apache2/sites-available/000-default.conf

# Evitar que libpq busque certificados SSL en /root/.postgresql al correr como www-data
export HOME=/var/www

# Asegurar permisos para www-data antes de iniciar servicios
chown -R www-data:www-data /var/www/html/storage /var/www/html/bootstrap/cache /var/www/html/public

# Verificar si DATABASE_URL o DB_HOST están configurados
if [ -z "${DATABASE_URL:-}" ] && [ -z "${DB_HOST:-}" ]; then
    echo "WARNING: Neither DATABASE_URL nor DB_HOST is set! Laravel will fail to connect to PostgreSQL (127.0.0.1:5432)." >&2
fi

# Crear enlace de storage, publicar assets y ejecutar migraciones en Supabase como www-data (preservando variables de entorno con -m)
su -m -s /bin/sh www-data -c "php artisan storage:link || true"
su -m -s /bin/sh www-data -c "php artisan mixpost:publish-assets --force || true"
su -m -s /bin/sh www-data -c "php artisan migrate --force"

# Crear usuario administrador inicial si se configuraron MIXPOST_ADMIN_EMAIL y MIXPOST_ADMIN_PASSWORD y no hay usuarios aún
su -m -s /bin/sh www-data -c 'php -r "
require \"vendor/autoload.php\";
\$app = require \"bootstrap/app.php\";
\$app->make(Illuminate\\Contracts\\Console\\Kernel::class)->bootstrap();
\$email = getenv(\"MIXPOST_ADMIN_EMAIL\");
\$pass = getenv(\"MIXPOST_ADMIN_PASSWORD\");
if (\$email && \$pass && \\App\\Models\\User::where(\"email\", \$email)->doesntExist()) {
    \\App\\Models\\User::create([
        \"name\" => \"Admin\",
        \"email\" => \$email,
        \"password\" => \\Illuminate\\Support\\Facades\\Hash::make(\$pass),
    ]);
    echo \"Admin user created: \" . \$email . PHP_EOL;
}
"' || true

# Iniciar Laravel Horizon y Scheduler como www-data en segundo plano
su -m -s /bin/sh www-data -c "php artisan horizon" &
su -m -s /bin/sh www-data -c "php artisan schedule:work" &

# Iniciar Apache en primer plano
exec apache2-foreground
