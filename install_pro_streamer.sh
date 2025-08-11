#!/usr/bin/env bash
set -euo pipefail

# ====== CONFIGURACIÓN ======
WEBROOT="/var/www/html"
HLS_ROOT="$WEBROOT/hls/live"
NGINX_CONF="/etc/nginx/nginx.conf"
RTMP_PORT="1935"      # Cambiar a 1936 si hay conflicto
HLS_PORT="88"         # Cambiar a 89 si hay conflicto
STREAM_KEY="stream"
LOG_DIR="/var/log/pro_streamer"
INSTALL_DIR="/opt/pro_streamer"

# ====== COLORES ======
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'
BOLD='\033[1m'

# ====== FUNCIONES ======
function header() {
    clear
    echo -e "${GREEN}"
    echo "  ____  _____ ____  ____  _____ ____  _     _____ _____ ____  "
    echo " |  _ \| ____|  _ \/ ___|| ____/ ___|| |   | ____| ____|  _ \ "
    echo " | |_) |  _| | |_) \___ \|  _| \___ \| |   |  _| |  _| | |_) |"
    echo " |  __/| |___|  _ < ___) | |___ ___) | |___| |___| |___|  _ < "
    echo " |_|   |_____|_| \_\____/|_____|____/|_____|_____|_____|_| \_\\"
    echo -e "${NC}"
    echo -e "==> ${BOLD}Instalador Pro Streamer para Raspberry Pi${NC}\n"
}

function check_root() {
    if [[ $EUID -ne 0 ]]; then
        echo -e "${RED}ERROR: Debes ejecutar este script como root. Usa 'sudo'.${NC}" >&2
        exit 1
    fi
}

function check_ports() {
    echo -e "${YELLOW}[+] Verificando puertos...${NC}"
    local ports=("$RTMP_PORT" "$HLS_PORT")
    for port in "${ports[@]}"; do
        if ss -tulnp | grep -q ":$port "; then
            echo -e "${RED}ERROR: El puerto $port está en uso por otro proceso.${NC}"
            ss -tulnp | grep ":$port "
            exit 1
        fi
    done
}

function install_dependencies() {
    echo -e "${YELLOW}[+] Instalando dependencias...${NC}"
    apt-get update
    apt-get install -y ffmpeg nginx libnginx-mod-rtmp
}

function configure_nginx() {
    echo -e "${YELLOW}[+] Configurando Nginx + RTMP...${NC}"

    # Backup de la configuración original
    cp "$NGINX_CONF" "${NGINX_CONF}.bak_$(date +%Y%m%d%H%M%S)"

    # Configuración optimizada para 1080p
    cat > "$NGINX_CONF" <<EOF
user www-data;
worker_processes auto;
pid /run/nginx.pid;
error_log $LOG_DIR/nginx_error.log;

events {
    worker_connections 1024;
}

rtmp {
    server {
        listen $RTMP_PORT;
        chunk_size 4096;
        
        application live {
            live on;
            record off;
            meta copy;
            allow publish 127.0.0.1;
            allow publish 192.168.0.0/16;
            deny publish all;
            
            hls on;
            hls_path $HLS_ROOT;
            hls_fragment 3s;
            hls_playlist_length 9s;
        }
    }
}

http {
    access_log $LOG_DIR/nginx_access.log;
    server {
        listen $HLS_PORT;
        root $WEBROOT;

        location /hls {
            types {
                application/vnd.apple.mpegurl m3u8;
                video/mp2t ts;
            }
            add_header Cache-Control no-cache;
            add_header Access-Control-Allow-Origin *;
        }
    }
}
EOF

    # Validar sintaxis
    if ! nginx -t; then
        echo -e "${RED}ERROR: Configuración de Nginx inválida. Revísala manualmente.${NC}"
        exit 1
    fi
}

function setup_directories() {
    echo -e "${YELLOW}[+] Creando directorios...${NC}"
    mkdir -p "$HLS_ROOT" "$LOG_DIR" "$INSTALL_DIR"
    chown -R www-data:www-data "$WEBROOT/hls" "$LOG_DIR"
    chmod 755 "$HLS_ROOT"
}

function create_management_script() {
    echo -e "${YELLOW}[+] Creando sistema de gestión...${NC}"

    cat > "$INSTALL_DIR/stream_manager" <<EOF
#!/usr/bin/env bash
case "\$1" in
    start|restart)
        systemctl restart nginx
        echo "Servicio de streaming reiniciado."
        ;;
    stop)
        systemctl stop nginx
        echo "Servicio de streaming detenido."
        ;;
    status)
        systemctl status nginx
        ;;
    logs)
        tail -f $LOG_DIR/nginx_{access,error}.log
        ;;
    *)
        echo "Uso: \$0 {start|stop|restart|status|logs}"
        exit 1
        ;;
esac
EOF

    chmod +x "$INSTALL_DIR/stream_manager"
    ln -sf "$INSTALL_DIR/stream_manager" /usr/local/bin/streamctl
}

function enable_services() {
    echo -e "${YELLOW}[+] Activando servicios...${NC}"
    systemctl daemon-reload
    systemctl enable nginx
    systemctl restart nginx
}

function show_summary() {
    local ip_address=$(hostname -I | awk '{print $1}')
    echo -e "${GREEN}"
    echo "=============================================="
    echo "       ¡INSTALACIÓN COMPLETADA CON ÉXITO!      "
    echo "=============================================="
    echo -e "${NC}"
    echo -e "${BOLD}Configuración OBS:${NC}"
    echo -e "  URL: ${GREEN}rtmp://${ip_address}:${RTMP_PORT}/live${NC}"
    echo -e "  Clave: ${GREEN}${STREAM_KEY}${NC}"
    echo -e "\n${BOLD}Reproducir Stream:${NC}"
    echo -e "  HLS: ${GREEN}http://${ip_address}:${HLS_PORT}/hls/live/stream.m3u8${NC}"
    echo -e "\n${BOLD}Gestión:${NC}"
    echo -e "  Iniciar/Reiniciar: ${GREEN}streamctl start${NC}"
    echo -e "  Detener: ${GREEN}streamctl stop${NC}"
    echo -e "  Estado: ${GREEN}streamctl status${NC}"
    echo -e "  Logs: ${GREEN}streamctl logs${NC}"
    echo -e "\n${YELLOW}Nota:${NC} Si hay problemas, revisa los logs en $LOG_DIR/"
}

# ====== EJECUCIÓN PRINCIPAL ======
header
check_root
check_ports
install_dependencies
setup_directories
configure_nginx
create_management_script
enable_services
show_summary
