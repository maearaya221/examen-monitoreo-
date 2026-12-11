# Recursos AWS de la EFT ADY1103 (Learner Lab, cuenta 471728194252, us-east-1)

| Recurso | Identificador |
|---|---|
| Bucket de artefactos | andysmotors-obs-eft-471728194252 (observabilidad.tar.gz) |
| VPC por defecto | vpc-0f9b9c3d9d53ff21e |
| Grupo de seguridad | sg-021c42a631369d2f4 (andys-motors-eft-sg) |
| AMI | ami-0f9601fd6d013c5fe (Amazon Linux 2023) |
| Instancia EC2 | i-0dcb478c58e2596b5 (andys-motors-eft, t3.medium, gp3 30 GiB cifrado) |
| Log Group | /andysmotors/plataformas (retención 30 días) |
| Namespace de métricas | AndysMotors (10 filtros métricos) |
| Tópico SNS | andysmotors-soporte-n1 (correo mae.araya@duocuc.cl) |
| Alarmas | AndysMotors-Agenda-ExitoBajoSLO, AndysMotors-CRM-OportunidadesSinCliente, AndysMotors-Pagos-NoAprobadosAnomalo, AndysMotors-Pagos-LatenciaP95SobreSLO |
| Dashboard CloudWatch | AndysMotors-EFT-Incidente |

IP de administración usada en el grupo de seguridad: 190.114.42.151/32 (cambia si cambia la red).

## Pendiente del usuario

- Confirmar el correo de suscripción de AWS SNS en mae.araya@duocuc.cl.
- Capturar el correo de ALARM (y el de OK) y guardarlo como
  `andys-motors-observabilidad-eft/evidencias/alarmas_sns/correo_alarma.png` y `correo_ok.png`.

## Limpieza al terminar (después de la defensa)

1. EC2 > Instancias > andys-motors-eft > Terminar.
2. CloudWatch > Alarmas: borrar las cuatro AndysMotors-*; Dashboards: AndysMotors-EFT-Incidente.
3. SNS: borrar andysmotors-soporte-n1. S3: vaciar y borrar el bucket de artefactos.
4. No tocar los recursos de la EFT de Arquitectura Cloud (CleanMarket).
