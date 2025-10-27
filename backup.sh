#!/bin/bash
# /root/scripts/backup-completo-restic.sh

# Cargar variables de entorno
source /root/.restic_env

LOG_FILE="/var/log/backup-restic.log"
DATE=$(date '+%Y-%m-%d %H:%M:%S')

echo "========================================" >> $LOG_FILE
echo "Backup iniciado: $DATE" >> $LOG_FILE
echo "========================================" >> $LOG_FILE

# Directorios a incluir en el backup
BACKUP_PATHS=(
    "/home"                    # Todos los sitios web, APIs, usuarios
    "/etc"                     # Configuraciones del sistema
    "/usr/local/hestia"        # Configuración de Hestia
    "/var/lib/mysql"           # Bases de datos MySQL (si no están corriendo)
    "/var/www"                 # Si tienes algo aquí
    "/root"                    # Scripts y configuraciones de root
    "/opt"                     # Aplicaciones personalizadas
)

# IMPORTANTE: Excluir directorios que no necesitas
EXCLUDE_PATTERNS=(
    --exclude='/home/*/tmp'
    --exclude='/home/*/cache'
    --exclude='*.log'
    --exclude='/home/*/.cache'
    --exclude='node_modules'
    --exclude='__pycache__'
    --exclude='.git'
    --exclude='/var/lib/mysql/ib_logfile*'
    --exclude='/var/lib/mysql/*.log'
)

# PASO 1: Dump de bases de datos (crítico para consistencia)
echo "Dumping bases de datos..." >> $LOG_FILE
mkdir -p /backup/db-dumps
rm -f /backup/db-dumps/*.sql.gz

# Obtener lista de bases de datos
DBS=$(mysql -e "SHOW DATABASES;" | grep -Ev "(Database|information_schema|performance_schema|mysql|sys)")

for DB in $DBS; do
    echo "  - Backing up database: $DB" >> $LOG_FILE
    mysqldump --single-transaction --routines --triggers --events \
        "$DB" | gzip > "/backup/db-dumps/${DB}_$(date +%Y%m%d).sql.gz"
done

# PASO 2: Modo mantenimiento de Nextcloud (si existe)
NEXTCLOUD_DIR="/home/admin/web/nube.encuentra-facil.com/public_html"
if [ -d "$NEXTCLOUD_DIR" ]; then
    echo "Activando modo mantenimiento de Nextcloud..." >> $LOG_FILE
    sudo -u admin php $NEXTCLOUD_DIR/occ maintenance:mode --on
fi

# PASO 3: Backup con Restic
echo "Iniciando backup con Restic..." >> $LOG_FILE

restic backup \
    "${BACKUP_PATHS[@]}" \
    /backup/db-dumps \
    "${EXCLUDE_PATTERNS[@]}" \
    --tag "auto-backup" \
    --verbose >> $LOG_FILE 2>&1

BACKUP_STATUS=$?

# PASO 4: Desactivar modo mantenimiento
if [ -d "$NEXTCLOUD_DIR" ]; then
    echo "Desactivando modo mantenimiento de Nextcloud..." >> $LOG_FILE
    sudo -u admin php $NEXTCLOUD_DIR/occ maintenance:mode --off
fi

# PASO 5: Verificar integridad
echo "Verificando integridad del backup..." >> $LOG_FILE
restic check --read-data-subset=5% >> $LOG_FILE 2>&1

# PASO 6: Limpiar backups antiguos (política de retención)
echo "Aplicando política de retención..." >> $LOG_FILE
restic forget \
    --keep-daily 7 \
    --keep-weekly 4 \
    --keep-monthly 6 \
    --prune \
    >> $LOG_FILE 2>&1

# PASO 7: Estadísticas
echo "Estadísticas del repositorio:" >> $LOG_FILE
restic stats >> $LOG_FILE 2>&1

if [ $BACKUP_STATUS -eq 0 ]; then
    echo "✅ Backup completado exitosamente: $(date)" >> $LOG_FILE
else
    echo "❌ Backup falló con código: $BACKUP_STATUS" >> $LOG_FILE
fi

echo "" >> $LOG_FILE
