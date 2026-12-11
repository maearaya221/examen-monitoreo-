#!/bin/bash
# =============================================================================
# user-data.sh - Arranque automático de la instancia andys-motors-eft
# -----------------------------------------------------------------------------
# Se pega en EC2 > Lanzar instancia > Detalles avanzados > Datos de usuario.
# Corre una sola vez, como root, en el primer arranque (Amazon Linux 2023).
# Deja funcionando, sin intervención manual:
#   - el entorno del caso (6 plataformas + PostgreSQL + HAProxy) del docente,
#   - el stack Prometheus + Grafana + node_exporter de este repositorio,
#   - el CloudWatch Agent enviando los seis logs a /andysmotors/plataformas,
#   - los filtros métricos, el tópico SNS, las alarmas, el dashboard y las etiquetas.
# Bitácora del arranque: /var/log/andys-bootstrap.log
# =============================================================================
set -euxo pipefail                                     # traza cada comando y se detiene ante un error
exec > >(tee -a /var/log/andys-bootstrap.log) 2>&1     # todo lo que imprime queda en la bitácora

export AWS_DEFAULT_REGION=us-east-1
CUENTA=$(aws sts get-caller-identity --query Account --output text)   # rol LabRole vía perfil de instancia
BUCKET="andysmotors-obs-eft-${CUENTA}"                 # bucket con el paquete de configuración del repositorio
CASO=/home/ec2-user/ADY1103-Activities                 # repositorio del docente (entorno y script de simulación)
OBS=/opt/andys-observabilidad                          # copia de este repositorio en la instancia

# --- 1. Paquetes: Docker, Git, CloudWatch Agent ------------------------------
dnf install -y docker git amazon-cloudwatch-agent
systemctl enable --now docker
usermod -aG docker ec2-user                            # ec2-user usa docker sin sudo al reconectarse
mkdir -p /usr/local/lib/docker/cli-plugins             # Amazon Linux no trae el plugin de Compose
curl -fsSL https://github.com/docker/compose/releases/download/v2.29.7/docker-compose-linux-x86_64 \
  -o /usr/local/lib/docker/cli-plugins/docker-compose
chmod +x /usr/local/lib/docker/cli-plugins/docker-compose

# --- 2. Entorno del caso (Manual 1 del docente) ------------------------------
sudo -u ec2-user git clone https://github.com/asanchezo-duoc/ADY1103-Activities.git "$CASO"
cd "$CASO/Casos/AndysMotors/demo"
cp .env.example .env
DBPASS=$(openssl rand -hex 12)                         # contraseña aleatoria de PostgreSQL, solo en la instancia
sed -i "s/^DB_PASSWORD=.*/DB_PASSWORD=${DBPASS}/" .env
sed -i 's/^ANDYS_ADMIN_TOKEN=.*/ANDYS_ADMIN_TOKEN=andys-lab/' .env   # token del panel de fallas que usa el script
chown ec2-user:ec2-user .env && chmod 600 .env
docker build -t andys-motors:local ./app               # una imagen para las seis plataformas
docker compose --profile todo up -d                    # crea la red demo_andys que usa Prometheus

# --- 3. Paquete de este repositorio desde S3 ---------------------------------
mkdir -p "$OBS"
aws s3 cp "s3://${BUCKET}/observabilidad.tar.gz" /tmp/observabilidad.tar.gz
tar xzf /tmp/observabilidad.tar.gz -C "$OBS"
chown -R ec2-user:ec2-user "$OBS"

# --- 4. Recursos de CloudWatch y SNS (antes del agente: los filtros cuentan desde su creación)
bash "$OBS/cloudwatch/crear_recursos.sh" || echo "AVISO: crear_recursos.sh falló; revisar y reintentar a mano"

# --- 5. CloudWatch Agent -----------------------------------------------------
cp "$OBS/cloudwatch/amazon-cloudwatch-agent.json" /opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json
/opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl -a fetch-config -m ec2 -s \
  -c file:/opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json

# --- 6. Stack Prometheus + Grafana + node_exporter ---------------------------
cd "$OBS/infraestructura"
echo "GRAFANA_ADMIN_PASSWORD=$(openssl rand -hex 16)" > .env   # clave de admin aleatoria; Grafana se usa en modo lectura anónima
chmod 600 .env
docker compose up -d

echo "ARRANQUE COMPLETO $(date -u +%FT%TZ)"
