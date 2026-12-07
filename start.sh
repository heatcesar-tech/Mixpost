#!/usr/bin/env bash
set -e

PORT="${PORT:-10000}"

# Ajustar puerto dinámico de Render en Apache
sed -i "s/80/${PORT}/g" /etc/apache2/ports.conf /etc/apache2/sites-available/000-default.conf

# Crear enlace de storage si no existe y ejecutar migraciones
php artisan storage:link || true
php artisan migrate --force || true
php artisan mixpost:publish-assets || true

# Iniciar Laravel Horizon y Scheduler en segundo plano
php artisan horizon &
php artisan schedule:work &

# Iniciar Apache en primer plano
exec apache2-foreground
