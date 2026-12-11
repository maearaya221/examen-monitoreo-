#!/bin/bash
# =============================================================================
# lanzar_ec2.sh - Crea el grupo de seguridad y lanza la instancia del caso
# -----------------------------------------------------------------------------
# Se ejecuta en AWS CloudShell (credenciales voclabs del Learner Lab).
# Requisito previo: el bucket andysmotors-obs-eft-<cuenta> con observabilidad.tar.gz
# (las carpetas infraestructura/, prometheus/, grafana/ y cloudwatch/ de este repositorio).
#   MI_IP=203.0.113.10 bash lanzar_ec2.sh
# =============================================================================
set -euo pipefail
export AWS_DEFAULT_REGION=us-east-1
MI_IP=${MI_IP:?indica tu IP pública: MI_IP=x.x.x.x}           # solo esta IP verá Grafana, Prometheus y el sitio
CUENTA=$(aws sts get-caller-identity --query Account --output text)
BUCKET=andysmotors-obs-eft-$CUENTA

# Script de arranque (user data) desde el paquete del repositorio
aws s3 cp "s3://$BUCKET/observabilidad.tar.gz" /tmp/obs.tgz && mkdir -p /tmp/obs && tar xzf /tmp/obs.tgz -C /tmp/obs

# VPC por defecto y grupo de seguridad de mínimo privilegio
VPC=$(aws ec2 describe-vpcs --filters Name=isDefault,Values=true --query 'Vpcs[0].VpcId' --output text)
SG=$(aws ec2 create-security-group --group-name andys-motors-eft-sg --vpc-id "$VPC" \
  --description "Andys Motors EFT: web, Grafana, Prometheus y HAProxy solo desde la IP del administrador; SSH solo desde EC2 Instance Connect" \
  --query GroupId --output text)
aws ec2 authorize-security-group-ingress --group-id "$SG" --ip-permissions "[
  {\"IpProtocol\":\"tcp\",\"FromPort\":22,\"ToPort\":22,\"IpRanges\":[{\"CidrIp\":\"18.206.107.24/29\",\"Description\":\"EC2 Instance Connect us-east-1\"}]},
  {\"IpProtocol\":\"tcp\",\"FromPort\":80,\"ToPort\":80,\"IpRanges\":[{\"CidrIp\":\"$MI_IP/32\",\"Description\":\"Sitio publico Andys Motors\"}]},
  {\"IpProtocol\":\"tcp\",\"FromPort\":3000,\"ToPort\":3000,\"IpRanges\":[{\"CidrIp\":\"$MI_IP/32\",\"Description\":\"Grafana\"}]},
  {\"IpProtocol\":\"tcp\",\"FromPort\":9090,\"ToPort\":9090,\"IpRanges\":[{\"CidrIp\":\"$MI_IP/32\",\"Description\":\"Prometheus\"}]},
  {\"IpProtocol\":\"tcp\",\"FromPort\":8404,\"ToPort\":8404,\"IpRanges\":[{\"CidrIp\":\"$MI_IP/32\",\"Description\":\"HAProxy stats y metrics\"}]}]"

# AMI más reciente de Amazon Linux 2023 (parámetro público de SSM)
AMI=$(aws ssm get-parameter --name /aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64 --query Parameter.Value --output text)

# Etiquetas FinOps aplicadas desde el lanzamiento (instancia y volumen)
T='{Key=Entorno,Value=lab},{Key=Proyecto,Value=andysmotors-observabilidad},{Key=Responsable,Value=equipo-sre@andysmotors.cl},{Key=CentroDeCostos,Value=CC-1100-TI},{Key=Plataforma,Value=transversal},{Key=Componente,Value=computo-monitoreo},{Key=AccionCorrectiva,Value=AC-1/AC-2/AC-3}'

# t3.medium (4 GiB): 8 contenedores del caso + Prometheus, Grafana y node_exporter.
# IMDSv2 obligatorio con hop limit 2, para que Grafana (en contenedor) use el rol LabRole.
# Volumen gp3 de 30 GiB cifrado.
aws ec2 run-instances --image-id "$AMI" --instance-type t3.medium --key-name vockey \
  --security-group-ids "$SG" --iam-instance-profile Name=LabInstanceProfile \
  --user-data file:///tmp/obs/infraestructura/user-data.sh \
  --metadata-options HttpTokens=required,HttpPutResponseHopLimit=2,HttpEndpoint=enabled \
  --block-device-mappings '[{"DeviceName":"/dev/xvda","Ebs":{"VolumeSize":30,"VolumeType":"gp3","Encrypted":true,"DeleteOnTermination":true}}]' \
  --tag-specifications "ResourceType=instance,Tags=[{Key=Name,Value=andys-motors-eft},$T]" \
                       "ResourceType=volume,Tags=[{Key=Name,Value=andys-motors-eft-raiz},$T]" \
  --query 'Instances[0].InstanceId' --output text
