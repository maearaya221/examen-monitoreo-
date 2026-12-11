#!/bin/bash
# =============================================================================
# crear_recursos.sh - Recursos de CloudWatch, SNS y etiquetas FinOps
# -----------------------------------------------------------------------------
# Se ejecuta en la propia EC2 (usa las credenciales temporales del rol LabRole
# a través de IMDSv2; no hay claves en el código). Es idempotente: se puede
# volver a ejecutar y deja todo en el mismo estado.
#
# Crea, en este orden:
#   1. Log Group /andysmotors/plataformas con retención de 30 días.
#   2. Diez filtros métricos -> namespace personalizado "AndysMotors".
#   3. Tópico SNS andysmotors-soporte-n1 con suscripción por correo.
#   4. Cuatro alarmas sobre las métricas personalizadas (AC-5).
#   5. Dashboard unificado AndysMotors-EFT-Incidente (AC-4).
#   6. Etiquetas de la taxonomía FinOps en todos los recursos (AC-6).
# Los filtros solo cuentan eventos posteriores a su creación: por eso se crean
# ANTES de iniciar el CloudWatch Agent y de lanzar la simulación.
# =============================================================================
set -euo pipefail                                   # se detiene ante el primer error

REGION=us-east-1                                    # región del Learner Lab
export AWS_DEFAULT_REGION=$REGION
LG=/andysmotors/plataformas                         # un Log Group, un Log Stream por plataforma
NS=AndysMotors                                      # namespace de las métricas personalizadas
TOPICO=andysmotors-soporte-n1                       # canal de notificación a soporte (Nivel 1)
CORREO=${CORREO_SOPORTE:-mae.araya@duocuc.cl}       # destinatario; se puede cambiar con la variable CORREO_SOPORTE
DASH=AndysMotors-EFT-Incidente                      # nombre del dashboard unificado
DIR=$(cd "$(dirname "$0")" && pwd)                  # carpeta de este script (para leer la plantilla del dashboard)

# Identidad de la instancia vía IMDSv2 (token de sesión de 6 horas)
TOKEN=$(curl -s -X PUT http://169.254.169.254/latest/api/token -H "X-aws-ec2-metadata-token-ttl-seconds: 21600")
IID=$(curl -s -H "X-aws-ec2-metadata-token: $TOKEN" http://169.254.169.254/latest/meta-data/instance-id)
CUENTA=$(aws sts get-caller-identity --query Account --output text)
echo "Instancia $IID en la cuenta $CUENTA"

# Taxonomía FinOps (EP4 mejorada): 5 claves obligatorias + Componente + AccionCorrectiva
etiquetas_kv() {   # $1 Responsable  $2 CentroDeCostos  $3 Plataforma  $4 Componente  $5 AccionCorrectiva
  echo "Entorno=lab Proyecto=andysmotors-observabilidad Responsable=$1 CentroDeCostos=$2 Plataforma=$3 Componente=$4 AccionCorrectiva=$5"
}
SRE="equipo-sre@andysmotors.cl CC-1100-TI"          # dueño de lo transversal
COM="equipo-comercial@andysmotors.cl CC-2100-COMERCIAL"   # dueño de agenda y CRM
FIN="equipo-finanzas@andysmotors.cl CC-3100-FINANZAS"     # dueño de pagos

# -----------------------------------------------------------------------------
# 1. Log Group con retención (un grupo que nunca expira es un hallazgo de costo)
# -----------------------------------------------------------------------------
aws logs create-log-group --log-group-name "$LG" 2>/dev/null || echo "Log Group ya existía"
aws logs put-retention-policy --log-group-name "$LG" --retention-in-days 30
aws logs tag-resource --resource-arn "arn:aws:logs:$REGION:$CUENTA:log-group:$LG" \
  --tags Entorno=lab,Proyecto=andysmotors-observabilidad,Responsable=equipo-sre@andysmotors.cl,CentroDeCostos=CC-1100-TI,Plataforma=transversal,Componente=logs-centralizados,AccionCorrectiva=AC-4

# -----------------------------------------------------------------------------
# 2. Filtros métricos: cada evento JSON que cumple el patrón suma 1 (o su
#    duración) a una métrica del namespace AndysMotors. default-value 0 hace
#    que los minutos sin eventos valgan 0 y no "sin datos".
# -----------------------------------------------------------------------------
filtro() {   # $1 nombre  $2 patrón  $3 valor  $4 unidad  $5 default (vacío = sin default)  $6 dimensiones JSON (opcional)
  local t="metricName=$1,metricNamespace=$NS,metricValue=$3,unit=$4"
  [ -n "${5:-}" ] && t="$t,defaultValue=$5"
  if [ -n "${6:-}" ]; then
    aws logs put-metric-filter --log-group-name "$LG" --filter-name "$1" --filter-pattern "$2" \
      --metric-transformations "[{\"metricName\":\"$1\",\"metricNamespace\":\"$NS\",\"metricValue\":\"$3\",\"unit\":\"$4\",\"dimensions\":$6}]"
  else
    aws logs put-metric-filter --log-group-name "$LG" --filter-name "$1" --filter-pattern "$2" --metric-transformations "$t"
  fi
  echo "  filtro $1"
}
echo "Filtros métricos:"
# Agenda: todo POST a /api/agendamientos (lo que el cliente pidió)
filtro AgendaSolicitudes '{ ($.servicio = "agenda") && ($.mensaje = "peticion atendida") && ($.metodo = "POST") && ($.ruta = "/api/agendamientos") }' 1 Count 0
# Agenda: el evento que el post-mortem encontró en los logs locales y nadie leía
filtro AgendamientosDescartados '{ $.mensaje = "agendamiento descartado sin persistir" }' 1 Count 0
# Mismo evento con la sucursal como dimensión, para saber a quién recontactar
filtro AgendamientosDescartadosPorSucursal '{ $.mensaje = "agendamiento descartado sin persistir" }' 1 Count "" '{"Sucursal":"$.sucursal"}'
# CRM: oportunidades creadas y las que quedaron sin cliente
filtro CRMOportunidadesCreadas '{ ($.servicio = "crm") && ($.mensaje = "peticion atendida") && ($.metodo = "POST") && ($.ruta = "/api/oportunidades") }' 1 Count 0
filtro CRMOportunidadesSinCliente '{ $.mensaje = "oportunidad creada sin cliente asociado" }' 1 Count 0
# Pagos: total, no aprobados (402 rechazo o 502 error) y latencia de cada pago
filtro PagosTotales '{ ($.servicio = "pagos") && ($.mensaje = "peticion atendida") && ($.metodo = "POST") && ($.ruta = "/api/pagos") }' 1 Count 0
filtro PagosNoAprobados '{ ($.servicio = "pagos") && ($.mensaje = "peticion atendida") && ($.metodo = "POST") && ($.ruta = "/api/pagos") && ($.status != 201) }' 1 Count 0
filtro PagosLatenciaMs '{ ($.servicio = "pagos") && ($.mensaje = "peticion atendida") && ($.metodo = "POST") && ($.ruta = "/api/pagos") }' '$.duracion_ms' Milliseconds
# Errores técnicos transversales
filtro ErroresDependencia '{ ($.mensaje = "timeout llamando a una dependencia") || ($.mensaje = "error de red llamando a una dependencia") || ($.mensaje = "el proveedor externo devolvio un error") }' 1 Count 0
filtro Errores5xx '{ ($.mensaje = "peticion atendida") && ($.status >= 500) }' 1 Count 0

# -----------------------------------------------------------------------------
# 3. SNS: canal de notificación a soporte
# -----------------------------------------------------------------------------
TOPIC_ARN=$(aws sns create-topic --name "$TOPICO" --query TopicArn --output text \
  --tags Key=Entorno,Value=lab Key=Proyecto,Value=andysmotors-observabilidad Key=Responsable,Value=equipo-sre@andysmotors.cl \
         Key=CentroDeCostos,Value=CC-1100-TI Key=Plataforma,Value=transversal Key=Componente,Value=notificacion Key=AccionCorrectiva,Value=AC-5)
YA=$(aws sns list-subscriptions-by-topic --topic-arn "$TOPIC_ARN" --query "Subscriptions[?Endpoint=='$CORREO'] | length(@)" --output text)
if [ "$YA" = "0" ]; then
  aws sns subscribe --topic-arn "$TOPIC_ARN" --protocol email --notification-endpoint "$CORREO" >/dev/null
  echo "Suscripción creada: confirmar el correo enviado a $CORREO antes de simular"
fi

# -----------------------------------------------------------------------------
# 4. Alarmas (todas notifican en ALARM y en OK, para cerrar el ciclo con soporte)
#    Umbrales en proporción y no en conteo absoluto: si Andys Motors abre más
#    sucursales, el volumen crece pero el porcentaje sigue siendo comparable
#    con el SLO, y la alarma no queda en ALARM permanente.
# -----------------------------------------------------------------------------
tags_json() {  # $1 Responsable $2 CC $3 Plataforma $4 AC
  echo "[{\"Key\":\"Entorno\",\"Value\":\"lab\"},{\"Key\":\"Proyecto\",\"Value\":\"andysmotors-observabilidad\"},{\"Key\":\"Responsable\",\"Value\":\"$1\"},{\"Key\":\"CentroDeCostos\",\"Value\":\"$2\"},{\"Key\":\"Plataforma\",\"Value\":\"$3\"},{\"Key\":\"Componente\",\"Value\":\"alertamiento\"},{\"Key\":\"AccionCorrectiva\",\"Value\":\"$4\"}]"
}
ratio() {  # $1 nombre $2 descripción $3 expresión $4 m1 $5 m2 $6 operador $7 umbral $8 etiqueta $9 tags
           # ${10} período en s (60)  ${11} períodos evaluados (3)  ${12} períodos en falla para alarmar (2)
  local P=${10:-60} N=${11:-3} M=${12:-2}
  aws cloudwatch put-metric-alarm --alarm-name "$1" --alarm-description "$2" \
    --metrics "[{\"Id\":\"e1\",\"Expression\":\"$3\",\"Label\":\"$8\",\"ReturnData\":true},
               {\"Id\":\"m1\",\"MetricStat\":{\"Metric\":{\"Namespace\":\"$NS\",\"MetricName\":\"$4\"},\"Period\":$P,\"Stat\":\"Sum\"},\"ReturnData\":false},
               {\"Id\":\"m2\",\"MetricStat\":{\"Metric\":{\"Namespace\":\"$NS\",\"MetricName\":\"$5\"},\"Period\":$P,\"Stat\":\"Sum\"},\"ReturnData\":false}]" \
    --comparison-operator "$6" --threshold "$7" --evaluation-periods "$N" --datapoints-to-alarm "$M" \
    --treat-missing-data notBreaching --alarm-actions "$TOPIC_ARN" --ok-actions "$TOPIC_ARN" --tags "$9"
  echo "  alarma $1"
}
echo "Alarmas:"
# AC-5 principal: porcentaje de agendamientos guardados bajo el SLO de éxito de negocio (99 %)
ratio AndysMotors-Agenda-ExitoBajoSLO \
  "INC-2026-1114 | Agenda confirma al cliente pero no guarda. Exito < 99 % (SLO) en 2 de 3 min. Revisar ultimo despliegue de Agenda y hacer rollback." \
  "100*(m1-m2)/m1" AgendaSolicitudes AgendamientosDescartados LessThanThreshold 99 "Agendamientos guardados (%)" "$(tags_json equipo-comercial@andysmotors.cl CC-2100-COMERCIAL agenda AC-5)"
# CRM: más del 1 % de oportunidades sin cliente (presupuesto de error del mismo SLO)
ratio AndysMotors-CRM-OportunidadesSinCliente \
  "INC-2026-1114 | Oportunidades sin cliente > 1 % en 2 de 3 min. Verificar el proceso de vinculacion cliente-oportunidad." \
  "100*m2/m1" CRMOportunidadesCreadas CRMOportunidadesSinCliente GreaterThanThreshold 1 "Oportunidades sin cliente (%)" "$(tags_json equipo-comercial@andysmotors.cl CC-2100-COMERCIAL crm AC-5)"
# Pagos: más del 15 % de pagos no aprobados (3,75 veces el 4 % normal), en 2 períodos seguidos de 2 min.
# Calibrado con la línea base: con ~25 pagos por minuto, 3 rechazos en 21 pagos ya son 14 % y la
# primera versión (10 %, 2 de 3 min) dio un falso positivo sin falla. Con períodos de 2 min cada
# evaluación tiene ~46 pagos y el 45 % de rechazo del incidente se sigue detectando en ~4 min.
ratio AndysMotors-Pagos-NoAprobadosAnomalo \
  "INC-2026-1114 | Pagos rechazados o con error > 15 % (normal 4 %) en 2 periodos seguidos de 2 min. Escalar al proveedor externo de pagos como Nivel 1, no como P3." \
  "100*m2/m1" PagosTotales PagosNoAprobados GreaterThanThreshold 15 "Pagos no aprobados (%)" "$(tags_json equipo-finanzas@andysmotors.cl CC-3100-FINANZAS pagos AC-5)" 120 2 2
# Pagos: latencia p95 sobre el SLO de 2 s
aws cloudwatch put-metric-alarm --alarm-name AndysMotors-Pagos-LatenciaP95SobreSLO \
  --alarm-description "INC-2026-1114 | p95 de POST /api/pagos > 2.000 ms (SLO 2 s, SLA 3 s) en 2 de 3 min. Revisar latencia del proveedor externo y de la base de datos." \
  --namespace "$NS" --metric-name PagosLatenciaMs --extended-statistic p95 --period 60 \
  --comparison-operator GreaterThanThreshold --threshold 2000 --evaluation-periods 3 --datapoints-to-alarm 2 \
  --treat-missing-data notBreaching --alarm-actions "$TOPIC_ARN" --ok-actions "$TOPIC_ARN" \
  --tags "$(tags_json equipo-finanzas@andysmotors.cl CC-3100-FINANZAS pagos AC-5)"
echo "  alarma AndysMotors-Pagos-LatenciaP95SobreSLO"

# -----------------------------------------------------------------------------
# 5. Dashboard unificado (plantilla del repositorio con la instancia y la cuenta)
# -----------------------------------------------------------------------------
sed -e "s/__INSTANCE_ID__/$IID/g" -e "s/__CUENTA__/$CUENTA/g" "$DIR/dashboard_unificado.json" > /tmp/dashboard.json
aws cloudwatch put-dashboard --dashboard-name "$DASH" --dashboard-body file:///tmp/dashboard.json --query 'DashboardValidationMessages' --output text
echo "Dashboard $DASH publicado"

# -----------------------------------------------------------------------------
# 6. Etiquetas FinOps de la instancia, su volumen, su interfaz de red y su grupo de seguridad
#    (los dashboards de CloudWatch no admiten etiquetas: se atribuyen por el prefijo AndysMotors-)
# -----------------------------------------------------------------------------
VOL=$(aws ec2 describe-instances --instance-ids "$IID" --query 'Reservations[0].Instances[0].BlockDeviceMappings[].Ebs.VolumeId' --output text)
ENI=$(aws ec2 describe-instances --instance-ids "$IID" --query 'Reservations[0].Instances[0].NetworkInterfaces[].NetworkInterfaceId' --output text)
SG=$(aws ec2 describe-instances --instance-ids "$IID" --query 'Reservations[0].Instances[0].SecurityGroups[].GroupId' --output text)
aws ec2 create-tags --resources $IID $VOL $ENI $SG --tags \
  Key=Entorno,Value=lab Key=Proyecto,Value=andysmotors-observabilidad Key=Responsable,Value=equipo-sre@andysmotors.cl \
  Key=CentroDeCostos,Value=CC-1100-TI Key=Plataforma,Value=transversal Key=Componente,Value=computo-monitoreo \
  Key=AccionCorrectiva,Value=AC-1/AC-2/AC-3
echo "Etiquetas aplicadas a $IID $VOL $ENI $SG"
echo "Listo."
