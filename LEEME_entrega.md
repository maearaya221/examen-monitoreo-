# EFT ADY1103 · qué queda en esta carpeta y qué falta para entregar

## Contenido

| Carpeta o archivo | Qué es |
|---|---|
| `andys-motors-observabilidad-eft/` | El repositorio completo: README (informe técnico), configuración comentada, dashboards, diagrama y evidencias |
| `presentacion/Presentacion_EFT_ADY1103_Matias_Araya_Perez.pptx` | Presentación ejecutiva (12 diapositivas, guion en las notas, 12 a 13 minutos) |
| `informe/Informe_EFT_ADY1103_Matias_Araya_Perez.pdf` | El README exportado a PDF, por si se quiere adjuntar también en AVA |
| `capturas/` | Todas las capturas en calidad completa |
| `enunciado/` | Pauta oficial y post-mortem del docente |
| `recursos_aws.md` | Identificadores de los recursos del Learner Lab y pasos de limpieza |

## Pendiente antes de entregar

1. Confirmar la suscripción de SNS en el correo mae.araya@duocuc.cl (asunto "AWS Notification - Subscription Confirmation").
   Con el lab encendido se puede forzar un aviso de prueba desde CloudShell:
   `aws cloudwatch set-alarm-state --alarm-name AndysMotors-Agenda-ExitoBajoSLO --state-value ALARM --state-reason "Prueba de notificacion a soporte"`
2. Capturar el correo de ALARM y el de OK y guardarlos, con esos nombres exactos, reemplazando los archivos de muestra:
   `andys-motors-observabilidad-eft/evidencias/alarmas_sns/correo_alarma.png` y `correo_ok.png`.
   En la presentación, pegar la captura sobre el recuadro punteado de la diápositiva 9.
3. Publicar el repositorio como público en GitHub con la cuenta de Matías (subir el contenido de
   `andys-motors-observabilidad-eft/` tal cual) y probar el enlace en una ventana privada.
4. Entregar en AVA: la presentación y el enlace del repositorio (y, si se quiere, el PDF del informe).
