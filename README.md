# Andys Motors · Plan de mejora de observabilidad tras el INC-2026-1114

Evaluación Final Transversal · ADY1103 Monitoreo y Observabilidad · Sección 002D
Matías Eduardo Araya Pérez · Duoc UC · diciembre de 2026

Informe técnico ejecutivo del rol de Ingeniero de Observabilidad e Infraestructura frente al
incidente de Nivel 1 del sábado 14 de noviembre de 2026 ("Sábado de agendas fantasma").
Todo lo que aquí se describe se desplegó en AWS Academy Learner Lab y se probó reproduciendo el
incidente con el script `simular_incidente.py` del docente.

---

## Declaración de uso de Inteligencia Artificial

Sí se utilizaron herramientas de Inteligencia Artificial en este encargo.

| Aspecto | Detalle |
|---|---|
| Herramienta | Claude (Anthropic), modelo Claude Opus 5.5, usado desde la aplicación de escritorio Claude (Claude Code) con la extensión Claude in Chrome, que operó la consola de AWS del Learner Lab, CloudShell y EC2 Instance Connect en el navegador |
| Propósito | Asistencia de punta a punta: (1) leer la pauta, el post-mortem y el código del docente y proponer la arquitectura; (2) escribir los archivos de configuración comentados, los scripts de despliegue y los tres dashboards; (3) operar la consola de AWS, CloudShell y EC2 Instance Connect para crear los recursos, lanzar la simulación y recalibrar dos umbrales con los datos de la línea base; (4) tomar las capturas de consola sin puntero y armar los GIF con un navegador sin interfaz; (5) redactar este README y la presentación ejecutiva. |
| Prompts | Solicitud principal: "ahora realiza la monitoreo y observabilidad, utiliza el mismo lab. analisa la evaluacion y realizala" (junto a la captura del ítem de la EFT en AVA). Indicaciones posteriores: "creame el informe, presentecaion, cuando realices capturas que no se vea el puntero del mouse"; "realiza todo lo que pida la evaluacion"; "todo guardalo en esta ruta (carpeta local de trabajo) y este es el repositorio del profesor https://github.com/asanchezo-duoc/ADY1103-Activities"; "da lo mismo el correo, despues yo le saco captura, dejo un apartado en el informe para pegarlas, sigue con lo demas". |
| Responsabilidad | Las cifras, umbrales y conclusiones provienen de la telemetría registrada durante la simulación y del post-mortem del docente. La defensa oral y las capturas del correo de SNS están a cargo de quien firma el informe |

---

## Índice

1. [Introducción](#1-introducción)
2. [Planteamiento del problema](#2-planteamiento-del-problema)
3. [Objetivos de la observabilidad](#3-objetivos-de-la-observabilidad)
4. [Desarrollo de la solución](#4-desarrollo-de-la-solución)
5. [Resultados de la simulación](#5-resultados-de-la-simulación)
6. [Estrategia FinOps y proyección financiera](#6-estrategia-finops-y-proyección-financiera)
7. [Conclusiones](#7-conclusiones)
8. [Estructura del repositorio y reproducción](#8-estructura-del-repositorio-y-reproducción)
9. [Referencias](#9-referencias)

---

## 1. Introducción

Andys Motors vende vehículos nuevos y usados en cinco sucursales: Santiago Centro, Providencia,
Maipú, Concepción y Viña del Mar. El negocio es presencial, pero el camino del cliente empieza en
línea: el sitio web no vende, sirve para revisar el catálogo, pedir contacto y agendar una visita.
La venta la cierra un ejecutivo en el CRM, y la reserva o el pie del vehículo se cobra en la
plataforma de Pagos, que autoriza cada transacción con un proveedor externo. Todo corre en AWS
sobre EC2, con una base de datos central y un balanceador HAProxy como puerta de entrada.

En este rubro cada visita agendada vale dinero aunque todavía no sea una venta. Con un ticket
promedio de CLP 14.800.000 y un margen bruto de 9 %, una visita que no llega a la sucursal le
cuesta a la empresa CLP 279.720 en valor esperado, porque el 21 % de las visitas termina en venta.
Por eso la tolerancia a fallas no se mide en minutos de servidor caído sino en clientes que no
aparecen, oportunidades que el vendedor no ve y reservas que no se pueden pagar.

Este informe continúa el trabajo de las evaluaciones parciales sobre la misma empresa: los niveles
de servicio de la EP1, el stack Prometheus y Grafana de la EP2, los logs centralizados en
CloudWatch de la EP3 y la auditoría FinOps de la EP4. El post-mortem del INC-2026-1114 deja claro
que esas propuestas se aprobaron pero nunca llegaron a producción. Este plan las convierte en una
plataforma funcionando y las prueba contra el mismo incidente.

## 2. Planteamiento del problema

### 2.1 Qué pasó el 14 de noviembre

Durante la Feria de Usados Certificados, el día de mayor tráfico del semestre, cuatro fallas se
encadenaron entre las 10:12 y las 14:50 sin que ninguna alerta se disparara:

| Hora | Falla | Lo que veía la infraestructura | Lo que vivía el negocio |
|---|---|---|---|
| 10:12 | Agenda 2.3.0 responde `201` pero no guarda (`agenda_silenciosa`) | Respuestas rápidas, cero errores | 486 clientes con una visita confirmada que no existía |
| 11:05 | Reporte de Marketing sin índice en la base primaria (`db_lenta`) | CPU de RDS en 71 %, sin alarma | 300 a 900 ms extra en cada consulta de stock, agenda, CRM y pagos |
| 11:40 | El proveedor de pagos pasa de 0,25 s a 3-8 s (`gateway_lento`) | CPU de EC2 bajo 46 % | Pagos lentos en caja, ticket P3 sin escalar |
| 12:10 | Se desactiva la vinculación cliente-oportunidad (`crm_huerfano`) | Nada | 163 oportunidades sin dueño |
| 12:30 | El antifraude del proveedor rechaza ~45 % (`gateway_rechazos`) | Nada | 229 de 412 pagos fallidos |

La detección llegó a las 13:20 por un reclamo de la sucursal Maipú, no por una alerta. El MTTD fue
de 3 h 08 min, el MTTR de 4 h 38 min y el impacto directo de CLP 154.843.440 (≈ USD 163.000), sin
contar 38 reseñas de una estrella en 48 horas.

### 2.2 Niveles de servicio afectados

Los niveles corporativos que Andys Motors adoptó a partir de la EP1 (sección 2.3 del post-mortem)
son los que se usan en todo este plan, en horario comercial de 09:00 a 19:00:

| SLI | Definición | SLO | SLA | Observado el 14-11 (10:00-15:00) | Resultado |
|---|---|---|---|---|---|
| Disponibilidad técnica | Respuestas no-5xx / total | ≥ 99,5 % | ≥ 99,0 % | 98,6 % (Pagos 85,9 %) | SLO y SLA incumplidos |
| Latencia p95 Sitio web | p95 del tiempo de respuesta | ≤ 2 s | ≤ 3 s | 1,9 s | Al límite |
| Latencia p95 Pagos | p95 del tiempo de respuesta | ≤ 2 s | ≤ 3 s | 7,4 s | SLO y SLA incumplidos |
| Éxito de negocio Agenda | Confirmados en BD / solicitados | ≥ 99 % | ≥ 98 % | 0 % entre 10:12 y 14:50 | SLO y SLA incumplidos |

El presupuesto de error mensual de los tres SLO se consumió completo en un solo día y se
congelaron los despliegues hasta fin de mes. Estos valores reemplazan los SLO de referencia que se
usaron en la EP4 y son los que fundamentan cada umbral de la sección 4.4.

### 2.3 Por qué nadie lo vio

El hallazgo central es que la observabilidad estaba diseñada desde la infraestructura. Las únicas
alarmas eran `CPUUtilization > 80 %` en EC2 y RDS, los health checks respondían `200` y HAProxy
mostraba todos los backends en verde. Las señales sí existían, pero nadie las recolectaba:

- `agendamientos_confirmados_total` se quedó plano desde las 10:12 mientras
  `agendamientos_solicitados_total` seguía subiendo. Las aplicaciones exponían esas métricas en
  `/metrics`, sin un Prometheus que las leyera.
- Cada agendamiento descartado quedó registrado como `"agendamiento descartado sin persistir"` en
  un archivo JSON local de cada servidor, sin centralizar.
- El proveedor de pagos tenía su propia métrica de latencia (`dependencia_request_duration_seconds`)
  y nadie la graficaba.
- Ningún panel traducía la falla a pesos, y por eso el problema de pagos se trató como un P3 durante una hora.

### 2.4 Comportamiento anómalo reproducido

El script `simular_incidente.py` del docente reproduce la misma línea de tiempo con el reloj
acelerado seis veces (un minuto real equivale a seis minutos del incidente) sobre las seis
plataformas del caso, más el aumento de tráfico del correo de campaña de las 10:30. La simulación
de este informe partió el 10 de diciembre de 2026 a las 11:12:55 (hora de Chile) y su bitácora
está en [`evidencias/bitacora/`](./evidencias/bitacora/). Durante la línea base apareció un hallazgo
que el post-mortem no menciona: el proveedor externo devuelve cerca de 1,4 % de respuestas
`502` en operación normal, lo que ya supera el 0,5 % de error que permite el SLO de disponibilidad
de Pagos. Se trata en la sección 4.4.

## 3. Objetivos de la observabilidad

Objetivo general: que si el INC-2026-1114 se repite, Andys Motors lo detecte en minutos, sepa qué
componente falló y cuánto dinero está perdiendo, y pueda justificar el costo de saberlo.

| # | Objetivo específico | Indicador de logro | Acción del post-mortem |
|---|---|---|---|
| O1 | Detectar cada una de las cuatro fallas en menos de 5 minutos | Tiempo entre la falla de la bitácora y la alarma o el cambio de color del dashboard | AC-1, AC-2, AC-5 |
| O2 | Medir los resultados del negocio y no solo la salud de los procesos | SLI de éxito de agenda, vinculación del CRM y pagos aprobados en tiempo real | AC-2 |
| O3 | Aislar la causa técnica sin entrar a los servidores | Consultas PromQL que separan base de datos, proveedor externo y CPU | AC-1 |
| O4 | Centralizar los logs de las seis plataformas y volverlos métricas | Log Group único, 10 filtros métricos y dashboard unificado | AC-4 |
| O5 | Avisar a soporte automáticamente | Alarma sobre métrica personalizada con notificación SNS en ALARM y OK | AC-5 |
| O6 | Expresar la falla en pesos chilenos | Pérdida por minuto y acumulada con los parámetros de la sección 4.2 del post-mortem | AC-3 |
| O7 | Saber quién paga la observabilidad y demostrar que conviene | Recursos etiquetados y proyección costo/beneficio | AC-6, AC-7 |

## 4. Desarrollo de la solución

### 4.1 Arquitectura integral propuesta

![Arquitectura de observabilidad de Andys Motors](./diagrama/arquitectura_observabilidad.png)

Diagrama editable en [`diagrama/arquitectura_observabilidad.drawio`](./diagrama/arquitectura_observabilidad.drawio) (draw.io / diagrams.net).

Por qué esta arquitectura y no otra:

- Híbrida a propósito. Prometheus y Grafana leen las métricas que las plataformas ya exponían en
  `/metrics` y las grafican cada 10 s, sin costo por serie. CloudWatch recibe los logs, que es
  donde estaba la evidencia de la agenda silenciosa, y aporta alarmas y notificación administradas
  que siguen funcionando aunque la instancia de monitoreo se caiga. Cada mitad cubre el punto
  ciego de la otra: Prometheus no guarda logs y CloudWatch cobra por cada métrica personalizada.
- Una sola instancia en el laboratorio. El docente propone `t3.medium` porque los ocho contenedores
  del caso más los tres del stack no caben en 2 GB. Para producción la proyección de la sección 6
  separa el monitoreo en su propia EC2, de modo que una saturación de la plataforma no apague el
  sistema que debe avisar de ella.
- Prometheus dentro de la red del caso. Se conecta a la red Docker `demo_andys` y llega a cada
  plataforma por el nombre de su contenedor, sin publicar puertos internos ni depender de la IP
  privada. node_exporter corre en la red del host para medir la tarjeta de red y el disco reales.
- Mínimo privilegio. El grupo de seguridad abre Grafana, Prometheus, el sitio y HAProxy solo a la
  IP del administrador, y SSH solo al rango de EC2 Instance Connect (`18.206.107.24/29`). El disco
  es gp3 cifrado, IMDSv2 es obligatorio y no hay credenciales en el código: el agente, Grafana y
  los scripts usan el rol LabRole.
- Infraestructura como código. `infraestructura/lanzar_ec2.sh` crea el grupo de seguridad y la
  instancia; `infraestructura/user-data.sh` instala Docker, levanta el entorno del docente, el
  stack de este repositorio y el CloudWatch Agent; `cloudwatch/crear_recursos.sh` crea los
  filtros, el tópico, las alarmas, el dashboard y las etiquetas. Todo el despliegue tardó
  2 minutos y medio desde el lanzamiento hasta "ARRANQUE COMPLETO".

![Instancia EC2](./evidencias/capturas/01_ec2_instancia_t3medium_labrole_imdsv2.jpg)
![Grupo de seguridad](./evidencias/capturas/02_grupo_seguridad_minimo_privilegio.jpg)

### 4.2 Métricas de infraestructura: exporters, targets y PromQL

[`prometheus/prometheus.yml`](./prometheus/prometheus.yml) define cuatro jobs y nueve targets:

| Job | Targets | Intervalo | Qué aporta |
|---|---|---|---|
| `plataformas-andys` | web, stock, agenda, crm, pagos, gateway-externo | 10 s | Métricas RED (`http_requests_total`, `http_request_duration_seconds`), dependencias y métricas de negocio |
| `haproxy` | `haproxy:8404` | 15 s | Exporter nativo de HAProxy 3.0: la vista del balanceador |
| `node` | `host.docker.internal:9100` | 15 s | CPU, memoria, disco y red de la EC2 |
| `prometheus` | `localhost:9090` | 15 s | Salud del propio monitoreo |

Las plataformas usan un intervalo de 10 s porque el objetivo O1 exige detectar en minutos: con
10 s una ventana `rate[2m]` tiene 12 muestras y no depende de un scrape aislado. Cada target lleva
las etiquetas `capa` y `criticidad`, y el job `node` descarta familias que no se grafican
(`metric_relabel_configs`) para no pagar cardinalidad inútil. La retención de datos se rota a los
15 días o a los 2 GB, lo que ocurra primero.

![Targets UP](./evidencias/capturas/07_prometheus_targets_9_de_9_up.jpg)

[`prometheus/reglas.yml`](./prometheus/reglas.yml) precalcula cada 15 s los SLI técnicos y de
negocio, la pérdida en CLP por minuto y el costo proyectado de la observabilidad, y define nueve
alertas. Las consultas para aislar fallas, explicadas una a una, están en
[`prometheus/consultas_promql.md`](./prometheus/consultas_promql.md). Las tres principales:

```promql
# Q1 · Plataformas cuyo p95 rompe el SLO de 2 s (aparece con db_lenta y gateway_lento)
histogram_quantile(0.95, sum by (servicio, le) (rate(http_request_duration_seconds_bucket{route!~"/health|/metrics"}[5m]))) > 2

# Q2 · Latencia p95 de cada dependencia: separa "Pagos está lento" de "el proveedor tiene lento a Pagos"
histogram_quantile(0.95, sum by (servicio, destino, le) (rate(dependencia_request_duration_seconds_bucket[5m])))

# Q3 · Top 3 de plataformas por proporción de respuestas 5xx (comparable con el SLO de 99,5 %)
topk(3, sum by (servicio) (rate(http_requests_total{status_code=~"5..",route!~"/health|/metrics"}[5m]))
      / sum by (servicio) (rate(http_requests_total{route!~"/health|/metrics"}[5m])))
```

Ejecución durante la simulación (horas de Prometheus en UTC, tres horas más que Chile):

| Consulta | Qué se ve | Evidencia |
|---|---|---|
| Q1 | Desde las 14:37 UTC Pagos y luego el proveedor externo quedan sobre 2 s; el resto de las plataformas no aparece porque cumple el SLO | ![Q1](./evidencias/capturas/18_promql_q1_plataformas_sobre_slo_latencia.jpg) |
| Q2 | `web → stock` y `web → crm` suben a ~0,9 s con `db_lenta` (14:34) y `pagos → gateway-externo` salta de 0,47 s a ~9 s con `gateway_lento` (14:40) | ![Q2](./evidencias/capturas/19_promql_q2_latencia_p95_dependencias.jpg) |
| Q3 | El proveedor y Pagos encabezan el ranking de 5xx | ![Q3](./evidencias/capturas/20_promql_q3_top3_errores_5xx.jpg) |
| Q4 | Arriba, la CPU de la EC2 no pasa de ~15 % en todo el incidente; abajo, el p95 de Pagos sube de 0,5 s a 2,2 s y luego a 9 s | ![Q4](./evidencias/capturas/21_promql_q4_cpu_vs_latencia_pagos.jpg) |
| Q5 | La brecha entre visitas pedidas y guardadas pasa de 0 a ~55 por minuto desde las 14:25 UTC | ![Q5](./evidencias/capturas/13_promql_q5_agendamientos_no_guardados_por_minuto.jpg) |

![Reglas cargadas](./evidencias/capturas/08_prometheus_reglas_registro_y_alerta.jpg)

### 4.3 Instrumentación y logs: del archivo local a la métrica personalizada

El CloudWatch Agent ([`cloudwatch/amazon-cloudwatch-agent.json`](./cloudwatch/amazon-cloudwatch-agent.json),
documentado clave por clave en [`cloudwatch/README.md`](./cloudwatch/README.md)) lee los seis
archivos de `/var/log/andysmotors/` y los envía cada 5 s a un solo Log Group,
`/andysmotors/plataformas`, con un Log Stream por plataforma y retención de 30 días, como en la
EP3. Además publica memoria y disco de la EC2, que EC2 no mide por defecto.

Sobre ese Log Group, diez filtros métricos convierten eventos JSON en métricas del namespace
`AndysMotors`. Es la instrumentación de negocio que pide el post-mortem, sin tocar el código de
las aplicaciones: la línea `"agendamiento descartado sin persistir"` que nadie leyó el 14 de
noviembre ahora suma 1 a `AgendamientosDescartados` en el mismo minuto en que ocurre.

| Métrica personalizada | Evento de log | Uso |
|---|---|---|
| `AgendaSolicitudes` | `POST /api/agendamientos` atendido por agenda | Denominador del éxito de agenda |
| `AgendamientosDescartados` | `agendamiento descartado sin persistir` | Numerador de la alarma principal |
| `AgendamientosDescartadosPorSucursal` | el mismo, con dimensión `Sucursal` | Lista de recontacto por sucursal |
| `CRMOportunidadesCreadas` / `CRMOportunidadesSinCliente` | `POST /api/oportunidades` / `oportunidad creada sin cliente asociado` | Vinculación del CRM |
| `PagosTotales` / `PagosNoAprobados` | `POST /api/pagos` / el mismo con `status != 201` | Proporción de pagos fallidos |
| `PagosLatenciaMs` | `POST /api/pagos`, valor `$.duracion_ms` | p95 de pagos en CloudWatch |
| `ErroresDependencia`, `Errores5xx` | timeouts, errores de red y del proveedor, respuestas 5xx | Errores técnicos transversales |

![Log Group](./evidencias/capturas/03_log_group_retencion_30d_10_filtros.jpg)
![Log streams](./evidencias/capturas/04_log_streams_seis_plataformas.jpg)
![Filtros métricos](./evidencias/capturas/05_filtros_metricos_agenda.jpg)

Logs Insights sobre el mismo Log Group muestra los descartes desde las 11:25 (14:25 UTC) y los reparte por sucursal: es la lista de recontacto que el 14 de noviembre se armó a mano después del incidente.

![Logs Insights descartados](./evidencias/capturas/14_logs_insights_descartados_desde_1425.jpg)
![Logs Insights por sucursal](./evidencias/capturas/15_logs_insights_descartados_por_sucursal.jpg)

### 4.4 Umbrales de alerta fundamentados en los SLO del rubro

Cada umbral se deriva de un SLO de la sección 2.2 o de un parámetro del post-mortem, no de un valor
por defecto. Dos reglas generales:

- Proporciones, no conteos. Un umbral como "más de 5 agendamientos descartados por minuto" deja la
  alarma en ALARM permanente cuando Andys Motors abra más sucursales y suba el volumen, o no se
  dispara un domingo con poco tráfico. Un porcentaje se compara directo con el SLO a cualquier escala.
- 2 de 3 minutos. Con pocas transacciones por minuto, un solo minuto malo puede ser ruido; exigir
  dos de tres mantiene la detección bajo 3 minutos y evita avisos por un dato aislado.

| Señal | Umbral de alerta | Ventana | Fundamento | Herramienta |
|---|---|---|---|---|
| Éxito de agendamiento | < 99 % | 2 de 3 min (CloudWatch) · 5 min durante 2 min (Prometheus) | SLO de éxito de negocio 99 %; bajo 98 % se incumple el SLA. Una visita perdida vale CLP 279.720 | Alarma `AndysMotors-Agenda-ExitoBajoSLO` y alerta `AgendaExitoBajoSLO` |
| Oportunidades sin cliente | > 1 % | 2 de 3 min | El mismo SLO de éxito de negocio aplicado al CRM: el presupuesto de error es 1 % | `AndysMotors-CRM-OportunidadesSinCliente` |
| Pagos no aprobados | > 15 % | 2 períodos seguidos de 2 min | El rechazo normal es 4 %; 15 % es 3,75 veces lo normal. Se evalúa cada 2 min para que cada punto tenga ~46 pagos y no un puñado. El 14-11 llegó a 45 % | `AndysMotors-Pagos-NoAprobadosAnomalo` |
| Latencia p95 de Pagos | > 2.000 ms | 2 de 3 min | SLO de latencia 2 s; SLA 3 s. El 14-11 llegó a 7,4 s | `AndysMotors-Pagos-LatenciaP95SobreSLO` |
| Latencia p95 del proveedor externo | > 1 s | 5 min durante 2 min | Lo normal es ~0,25 s; aviso temprano de `gateway_lento` antes de que Pagos rompa su SLO | Alerta `ProveedorPagosLento` (ticket) |
| Respuestas 5xx | > 7,2 % (14,4 × 0,5 %) | 5 min durante 2 min | Quema rápida del presupuesto de error del SLO de 99,5 %: a ese ritmo se consume el 2 % del presupuesto mensual en una hora | Alerta `QuemaRapidaPresupuestoDisponibilidad` |
| CPU de la EC2 | > 80 % | 5 min | Se conserva como alerta de capacidad, no como indicador de servicio: el 14-11 nunca pasó de 46 % | Alerta `CPUInstanciaAlta` (ticket) |

Dos umbrales se corrigieron con datos de la propia simulación, y se deja constancia porque es
justamente el ciclo que el post-mortem pide institucionalizar.

La alarma de pagos partió con 10 % en 2 de 3 minutos. En la línea base, sin ninguna falla, pasó a
ALARM a las 11:26:24: con unos 25 pagos por minuto, 3 rechazos sobre 21 pagos ya son 14 %. El
rechazo real de esos doce minutos fue 4,6 % (14 de 303 pagos), es decir, el umbral estaba bien
pensado pero la muestra por minuto era demasiado chica. Se recalibró a períodos de 2 minutos (en la
línea base el peor período quedó en 7,3 %) con umbral de 15 %, lo que lleva el falso positivo
esperado a uno cada varias semanas sin perder la falla real.

El umbral de disponibilidad también se corrigió con un dato de la propia simulación. La primera
versión alertaba con más de 0,5 % de 5xx, el valor literal del SLO. En la línea base, sin ninguna
falla encendida, Pagos y el proveedor ya devolvían 1,4 % de `502` y la alerta quedó disparada
antes de empezar el incidente. Una alerta que siempre está roja es la que se termina ignorando, así
que se reemplazó por la quema rápida del presupuesto de error, que es la práctica recomendada en
SRE. El dato no se descarta: a ese ritmo Pagos consume el presupuesto mensual de disponibilidad en
unos 11 días, y la recomendación es revisar el SLA con el proveedor de pagos.

### 4.5 Alarmas y notificaciones

Las cuatro alarmas de CloudWatch apuntan a métricas personalizadas del namespace `AndysMotors` y
notifican al tópico SNS `andysmotors-soporte-n1` tanto al pasar a ALARM como al volver a OK, para
que soporte sepa cuándo se cerró el problema. La descripción de cada alarma dice qué revisar
primero, porque el post-mortem mostró que un aviso sin contexto se clasifica mal (el ticket P3 de
pagos).

![Alarmas antes del incidente](./evidencias/capturas/06_alarmas_correcto_antes_del_incidente.jpg)

Las cuatro alarmas con las fallas encendidas, con su hora de cambio a ALARM (UTC), y las alertas de Prometheus disparadas en el mismo período:

![Cuatro alarmas de CloudWatch en ALARM durante el incidente](./evidencias/capturas/25_cuatro_alarmas_en_alarma_durante_incidente.jpg)

![Alertas de Prometheus en estado firing durante el incidente](./evidencias/capturas/26_prometheus_alertas_firing_durante_incidente.jpg)

### 4.6 Los tres dashboards de Grafana

Los dashboards se provisionan como código desde [`grafana/dashboards/`](./grafana/dashboards/):
nadie puede modificarlos a mano y cualquier cambio queda versionado. Grafana abre en modo de solo
lectura para que la sala de crisis los vea sin credenciales. Los tres cumplen los mínimos de la pauta:

| Dashboard | Audiencia y lenguaje | Paneles | Tipos de visualización | Semaforización |
|---|---|---|---|---|
| 1. Infraestructura (SRE) | Equipo técnico, jerga técnica: p95, 5xx, req/s, targets | 13 | Stat, gauge, bar gauge, time series, state timeline | Latencia 2 s amarillo / 3 s rojo; 5xx 0,5 % / 1 %; CPU 70 % / 85 % |
| 2. Negocio (Gerencia Comercial) | Gerencia, lenguaje ejecutivo: "visitas que sí quedaron guardadas" | 9 | Stat, gauge, time series, torta, bar gauge | Verde ≥ 99 %, amarillo bajo la meta, rojo bajo el compromiso de 98 % |
| 3. Costos y Pérdidas (Gerencia General y Finanzas) | Finanzas, pesos y dólares: "¿dónde se pierde el dinero?" | 8 | Stat, time series apilada, torta, bar gauge, CloudWatch | Pérdida en verde / amarillo sobre CLP 1 M / rojo sobre CLP 5 M |

Todos los paneles tienen título en lenguaje de su audiencia, ejes rotulados con unidad y una
descripción (ícono ⓘ) que explica de dónde sale el número. La pérdida en pesos se calcula con los
parámetros de la Gerencia Comercial:

```promql
# Pérdida acumulada en el rango visible (CLP)
clamp_min(sum(increase(agendamientos_solicitados_total[$__range])) - sum(increase(agendamientos_confirmados_total[$__range])), 0) * 279720
+ clamp_min(sum(increase(oportunidades_creadas_total[$__range])) - sum(increase(oportunidades_vinculadas_total[$__range])), 0) * 186480
+ clamp_min(sum(increase(pagos_total{resultado!="aprobado"}[$__range])) - 0.04 * sum(increase(pagos_total[$__range])), 0) * 0.22 * 1132200
```

En pagos solo se valoriza el exceso sobre el 4 % de rechazo normal, y de ese exceso solo el 22 %
que abandona la compra (47 de 213 en el incidente), igual que el cálculo del post-mortem.

Estado de cada dashboard en operación normal, antes de encender las fallas (la semaforización en verde es la referencia contra la que se compara el incidente en la sección 5.1):

| Infraestructura | Negocio | Costos y Pérdidas |
|---|---|---|
| ![Infraestructura antes](./evidencias/capturas/27_grafana_infraestructura_antes.jpg) | ![Negocio antes](./evidencias/capturas/29_grafana_negocio_antes.jpg) | ![Costos antes](./evidencias/capturas/31_grafana_costos_antes.jpg) |

### 4.7 Dashboard unificado en CloudWatch

`AndysMotors-EFT-Incidente` ([`cloudwatch/dashboard_unificado.json`](./cloudwatch/dashboard_unificado.json))
centraliza en una pantalla lo que viene de los logs del incidente: el estado de las cuatro alarmas,
las métricas de los filtros con las líneas del SLO y del SLA, el éxito de agenda calculado con
Metric Math, los descartados por sucursal con `SEARCH`, la CPU y la memoria de la EC2 para
demostrar que no eran la causa, el volumen de logs ingeridos y cuatro consultas de Logs Insights
(eventos warn/error por plataforma, descartados por sucursal, p95 por plataforma calculado desde
los logs y últimos errores con su `request_id` para trazar una transacción de punta a punta).

![Dashboard unificado durante el incidente](./evidencias/capturas/23_dashboard_unificado_cloudwatch_durante_incidente.jpg)

Con las fallas encendidas se ven a la vez tres alarmas en rojo, el éxito de agenda en 0 %, los descartes repartidos por sucursal, el p95 de Pagos sobre la banda del SLA, las oportunidades sin cliente al 100 % y, en el mismo panel, la CPU y la memoria de la EC2 planas: la prueba de que no era un problema de capacidad.

## 5. Resultados de la simulación

### 5.1 Evidencias dinámicas: los tres dashboards reaccionando al incidente

Cada GIF es un time-lapse de la simulación completa: un fotograma cada 40 segundos desde las
11:12:55 hasta el cierre, con Grafana refrescando en vivo. Se ven las cuatro fallas encenderse
y apagarse en el mismo orden del post-mortem.

**Infraestructura.** Mientras la CPU de la EC2 se queda baja, la latencia p95 de Pagos cruza la
banda amarilla y roja con `gateway_lento`, la latencia hacia `gateway-externo` se separa del resto
y HAProxy muestra los 4xx de pagos con `gateway_rechazos`.

![Dashboard de Infraestructura](./evidencias/dashboards_dinamicos/infraestructura.gif)

**Negocio.** La línea verde de visitas guardadas cae a cero a las 11:24:55 mientras la azul
sigue subiendo: es la agenda silenciosa, la misma falla que el 14 de noviembre no movió ningún
indicador técnico. El stat de visitas guardadas pasa a rojo y la lista por sucursal se llena.

![Dashboard de Negocio](./evidencias/dashboards_dinamicos/negocio.gif)

**Costos y Pérdidas.** La pérdida por minuto pasa de cero a unos CLP 43 millones por minuto en el
peor momento y la pérdida acumulada de la simulación llega a CLP 673.372.856, al lado del costo
mensual de la observabilidad.

![Dashboard de Costos y Pérdidas](./evidencias/dashboards_dinamicos/costos_finops.gif)

Capturas estáticas de los mismos tableros con las fallas encendidas, para comparar con las de la sección 4.6:

| Infraestructura | Negocio | Costos y Pérdidas |
|---|---|---|
| ![Infraestructura durante](./evidencias/capturas/28_grafana_infraestructura_durante.jpg) | ![Negocio durante](./evidencias/capturas/30_grafana_negocio_durante.jpg) | ![Costos durante](./evidencias/capturas/32_grafana_costos_durante.jpg) |

**Cómo leer los montos del dashboard de Costos.** El generador de tráfico del script envía muchas más
transacciones por minuto que Andys Motors el 14 de noviembre (unos 25 pagos por minuto contra 2,6 en
el incidente real), por eso la pérdida en pesos que muestra el tablero en la simulación es
varias veces mayor que la del post-mortem (CLP 154.843.440 en 278 minutos, un promedio de
CLP 556.991 por minuto). Esos montos no son una proyección de pérdida real: sirven para comprobar
que el tablero reacciona y se pone en rojo en el minuto en que cae el éxito de negocio. La cifra
real de referencia para la relación costo/beneficio es la del post-mortem (sección 6.3).

### 5.2 Tiempos de detección frente al post-mortem

La bitácora del script registra la hora real de cada falla. La tabla compara esa hora con el
primer aviso de cada herramienta. La simulación comprime el día seis veces, pero las ventanas de
las alarmas corren en minutos reales: el tiempo de detección medido es el que tendría un incidente
real.

| Causa | Alarma que la detectó | Hora de ALARM (UTC) | Detección medida | Detección el 14-11 |
|---|---|---|---|---|
| Agenda silenciosa (visitas no guardadas) | `AndysMotors-Agenda-ExitoBajoSLO` | 14:26:04 (falla encendida a las 14:24:55) | 1,2 min | 3 h 08 min: la detectó la sucursal Maipú a las 13:20 |
| Pagos lentos (proveedor con latencia alta) | `AndysMotors-Pagos-LatenciaP95SobreSLO` | 14:41:11 | 1,5 min | Ticket P3 a las 12:45, sin escalar hasta las 13:35 |
| CRM: oportunidades sin cliente | `AndysMotors-CRM-OportunidadesSinCliente` | 14:46:54 | 0,5 min | Sin alerta automática: 0 alertas en todo el incidente |

La cuarta alarma, `AndysMotors-Pagos-NoAprobadosAnomalo`, pasó a ALARM a las 14:51:06 con la falla de
rechazos del proveedor. Las horas de ALARM provienen de la consola de CloudWatch
([captura](./evidencias/capturas/25_cuatro_alarmas_en_alarma_durante_incidente.jpg)).

Con la observabilidad propuesta, las tres fallas se detectan entre 0,5 y 1,5 minutos después de
encenderse, frente a las 3 horas 8 minutos que tardó el 14 de noviembre en aparecer la primera señal
(y sin ninguna alerta automática). La alarma de agenda, que es la falla que el post-mortem identifica
como la más costosa y la que no movía ningún indicador técnico, se disparó 1,2 minutos después de
encenderse, más de 150 veces más rápido que la detección por un cliente en el mesón. Ese tiempo es el
que usa la proyección financiera de la sección 6.3.

### 5.3 Trazabilidad de la métrica personalizada, de punta a punta

La secuencia completa de la alarma principal, con evidencia de cada eslabón:

| # | Eslabón | Evidencia |
|---|---|---|
| 1 | La bitácora registra `agenda_silenciosa ON` | [Bitácora CSV](./evidencias/bitacora/bitacora_incidente_20261210-141255.csv): `14:24:55 UTC · agenda_silenciosa · ON` |
| 2 | Agenda escribe `"agendamiento descartado sin persistir"` en `/var/log/andysmotors/agenda.log` y el CloudWatch Agent lo envía al stream `agenda` | [Evento JSON en el stream `agenda`](./evidencias/capturas/17_log_json_agendamiento_descartado_stream_agenda.jpg) |
| 3 | El filtro `AgendamientosDescartados` suma 1 a la métrica personalizada | [Métrica `AndysMotors/AgendamientosDescartados` igual a las solicitudes desde 14:25](./evidencias/capturas/16_metricas_personalizadas_agenda_solicitudes_vs_descartados.jpg) |
| 4 | Metric Math calcula `100*(m1-m2)/m1` bajo 99 % en 2 de 3 minutos | [Alarma en ALARM](./evidencias/capturas/09_alarma_agenda_en_alarma_grafico.jpg) · [Definición](./evidencias/capturas/10_alarma_agenda_detalle_metric_math.jpg) |
| 5 | CloudWatch ejecuta la acción hacia `andysmotors-soporte-n1` | [Historial: Successfully executed action](./evidencias/capturas/11_historial_alarma_accion_sns_ejecutada.jpg) |
| 6 | Soporte recibe el correo de ALARM y luego el de OK | [Correo de alarma](./evidencias/alarmas_sns/correo_alarma.png) · [Correo de recuperación](./evidencias/alarmas_sns/correo_ok.png) |

![Historial de la alarma](./evidencias/capturas/11_historial_alarma_accion_sns_ejecutada.jpg)

#### Correos de notificación recibidos por soporte

Capturas del buzón de soporte con la notificación de Amazon SNS al pasar a ALARM y al volver a OK:

![Correo de ALARM de Amazon SNS](./evidencias/alarmas_sns/correo_alarma.png)

![Correo de OK de Amazon SNS](./evidencias/alarmas_sns/correo_ok.png)

## 6. Estrategia FinOps y proyección financiera

### 6.1 Taxonomía de etiquetas

Se mantiene la taxonomía de la EP4 (cinco claves obligatorias con valores cerrados) y se mejora con
dos claves nuevas que responden preguntas que el post-mortem dejó abiertas:

| Clave | Pregunta | Valores | Origen |
|---|---|---|---|
| `Entorno` | ¿En qué ambiente vive? | `prod` · `qa` · `dev` · `lab` | EP4 |
| `Proyecto` | ¿A qué iniciativa pertenece? | `andysmotors-observabilidad` | EP4 |
| `Responsable` | ¿Quién responde por el recurso y su gasto? | `equipo-sre@` · `equipo-comercial@` · `equipo-finanzas@andysmotors.cl` | EP4 |
| `CentroDeCostos` | ¿Qué área lo paga (chargeback)? | `CC-1100-TI` · `CC-2100-COMERCIAL` · `CC-3100-FINANZAS` | EP4 |
| `Plataforma` | ¿Qué sistema de negocio soporta? | `web` · `stock` · `agenda` · `crm` · `pagos` · `transversal` | EP4 |
| `Componente` | ¿Qué función cumple dentro de la observabilidad? | `computo-monitoreo` · `logs-centralizados` · `alertamiento` · `notificacion` · `artefactos-configuracion` | Nueva |
| `AccionCorrectiva` | ¿Qué acción del post-mortem justifica su costo? | `AC-1` a `AC-7` | Nueva |

`Componente` permite separar en Cost Explorer cuánto cuesta mirar (cómputo del stack), cuánto
cuesta guardar (logs) y cuánto cuesta avisar (alarmas y SNS), que son las tres palancas de
optimización. `AccionCorrectiva` amarra cada peso gastado a una acción aprobada por la gerencia:
si mañana se quiere recortar, se ve qué riesgo del post-mortem se reabre.

La atribución sigue al dueño del riesgo y no al que opera el recurso. Las alarmas de agenda y CRM
las paga Comercial, la de pagos la paga Finanzas, y lo transversal (instancia, logs, tópico,
bucket) lo paga TI:

| Recurso | Responsable | CentroDeCostos | Plataforma | Componente | AccionCorrectiva |
|---|---|---|---|---|---|
| EC2 `andys-motors-eft`, su volumen EBS, su interfaz de red y su grupo de seguridad | equipo-sre | CC-1100-TI | transversal | computo-monitoreo | AC-1/AC-2/AC-3 |
| Log Group `/andysmotors/plataformas` | equipo-sre | CC-1100-TI | transversal | logs-centralizados | AC-4 |
| Tópico SNS `andysmotors-soporte-n1` | equipo-sre | CC-1100-TI | transversal | notificacion | AC-5 |
| Bucket `andysmotors-obs-eft-<cuenta>` | equipo-sre | CC-1100-TI | transversal | artefactos-configuracion | AC-1/AC-4 |
| Alarmas de agenda y CRM | equipo-comercial | CC-2100-COMERCIAL | agenda · crm | alertamiento | AC-5 |
| Alarmas de pagos | equipo-finanzas | CC-3100-FINANZAS | pagos | alertamiento | AC-5 |

Las etiquetas se aplican desde el lanzamiento (`--tag-specifications`) y desde el script, no a
mano, para que ningún recurso nazca sin dueño. Los dashboards de CloudWatch no admiten etiquetas;
se atribuyen por la convención de nombre `AndysMotors-`. A diferencia de la EP4, no se propone
una SCP que niegue `PutMetricAlarm` sin etiquetas, porque bloquearía la actualización de alarmas
existentes (la actualización no reenvía etiquetas); la obligatoriedad se controla en el código de
despliegue y con una Tag Policy de reporte.

![Etiquetas FinOps aplicadas a los 11 recursos](./evidencias/capturas/24_etiquetas_finops_11_recursos.jpg)

### 6.2 Costo de la plataforma de observabilidad

Proyección mensual para producción, a precio de lista de us-east-1, con el diseño B de la EP4
(retención de 30 días, sin dimensión `InstanceId` en métricas de negocio, resolución estándar).
El volumen de logs no es un supuesto: se midió en la simulación y se escaló al tráfico real.

Precios de lista de us-east-1, con el tipo de cambio de referencia del post-mortem (1 USD = CLP 950).
El detalle completo del cálculo está en [`finops/proyeccion_costos.md`](./finops/proyeccion_costos.md).

| Componente | Cálculo | USD/mes | Etiqueta `Componente` |
|---|---|---|---|
| EC2 t3.medium dedicada a Prometheus y Grafana | 0,0416 USD/h × 730 h | 30,37 | `computo-monitoreo` |
| EBS gp3 50 GiB para la TSDB (15 días de retención) | 50 GiB × 0,08 USD | 4,00 | `computo-monitoreo` |
| CloudWatch Logs, ingesta | 10,29 GB × 0,50 USD | 5,14 | `logs-centralizados` |
| CloudWatch Logs, almacenamiento 30 días | 10,29 GB × 0,03 USD | 0,31 | `logs-centralizados` |
| Métricas personalizadas (14 de filtros + 2 del agente) | 16 × 0,30 USD | 4,80 | `alertamiento` |
| Alarmas (7 métricas en 4 alarmas) | 7 × 0,10 USD | 0,70 | `alertamiento` |
| Dashboard unificado de CloudWatch | 1 × 3,00 USD | 3,00 | `logs-centralizados` |
| Logs Insights (~100 GB escaneados al mes) | 100 GB × 0,005 USD | 0,50 | `logs-centralizados` |
| API de CloudWatch desde Grafana (GetMetricData) | ~86.400 consultas × 0,01 USD / 1.000 | 0,86 | `computo-monitoreo` |
| SNS por correo | primeras 1.000 notificaciones sin costo | 0,00 | `notificacion` |
| **Total mensual** | | **49,68** | |
| **Total anual** | | **USD 596,18 ≈ CLP 566.371** | |

El volumen de logs se midió: la simulación ingirió 30,0 MB en 1 hora (15 peticiones por segundo en
promedio). Ese tráfico es varias veces mayor que el real (el 14 de noviembre Pagos procesó 412 pagos
en 2 h 40 min, unos 2,6 por minuto, y la simulación procesó unos 25 por minuto). Aun así, la
proyección asume ese volumen durante las 300 horas comerciales del mes más un 10 % fuera de
horario (343 horas equivalentes, 10,29 GB al mes). Es un escenario deliberadamente conservador: si
el tráfico real es menor, el costo baja.

El panel de costos de Grafana publica constantes de una versión anterior del cálculo (9,84 GB de
logs, 15 series y 6 métricas de alarma, total USD 48,29); la tabla de arriba es la cifra vigente.

### 6.3 Relación costo/beneficio frente al INC-2026-1114

El post-mortem valoriza el incidente en **CLP 154.843.440** con 278 minutos de degradación, un
promedio de CLP 556.991 por minuto. El modelo de beneficio es simple y explícito: la pérdida de cada
causa es proporcional al tiempo que estuvo activa. Con el plan, cada falla dura su tiempo de
detección medido en la simulación más 30 minutos de respuesta (los 15 minutos de MTTA que registró
el post-mortem y 15 minutos para el rollback, reactivar la vinculación o escalar al proveedor).

| Causa | Ventana el 14-11 | Pérdida el 14-11 | Detección medida | Ventana con el plan | Pérdida con el plan |
|---|---|---|---|---|---|
| Agenda (visitas no guardadas) | 278 min | CLP 76.083.840 | 1,2 min | 31 min | CLP 8.538.906 |
| CRM (oportunidades sin cliente) | 145 min | CLP 12.121.200 | 0,5 min | 30 min | CLP 2.549.632 |
| Pagos (reservas no pagadas) | 160 min | CLP 53.213.400 | 1,5 min | 32 min | CLP 10.476.388 |
| Costos operativos (sala de crisis, call center, compensaciones) | | CLP 13.425.000 | | proporcional a agenda | CLP 2.239.101 |
| **Total** | | **CLP 154.843.440** | | | **CLP 23.804.026** |

| Indicador | Valor |
|---|---|
| Pérdida evitada en un incidente como el INC-2026-1114 | **CLP 131.039.414** (85 % del total) |
| Costo anual de la observabilidad propuesta | CLP 566.371 (USD 596,18) |
| Retorno: pérdida evitada / costo anual | **231 veces** |
| Un año de observabilidad equivale a | **1,0 minutos** del incidente |
| Punto de equilibrio | evitar 1,0 minutos de una falla como esta en todo el año |

Aunque la respuesta tarde el doble (60 minutos en vez de 30), la pérdida evitada sigue siendo de
CLP 99.157.681 solo en ventas, cientos de veces el costo anual. Dicho en términos de gerencia: el
sistema se paga con el primer minuto que acorta de un incidente de Nivel 1, y en el INC-2026-1114
habría acortado más de cuatro horas.

### 6.4 Hallazgos de costo y de nivel de servicio

| # | Hallazgo | Evidencia | Recomendación |
|---|---|---|---|
| H1 | La única alarma heredada (CPU > 80 %) no habría sonado nunca: la CPU de la EC2 se mantuvo baja durante las cuatro fallas | Panel de CPU del dashboard de Infraestructura y consulta Q4 | Mantenerla como alerta de capacidad, no como indicador de servicio |
| H2 | El proveedor externo devuelve ~1,4 % de `502` en operación normal: quema el presupuesto de error de Pagos 2,8 veces más rápido de lo que el SLO permite | Línea base de la simulación (alerta de 5xx disparada sin falla) | Revisar el SLA con el proveedor y medir su disponibilidad por separado |
| H3 | `db_lenta` por sí sola lleva el p95 de Pagos sobre los 2 s del SLO: el reporte de Marketing contra la base primaria afecta directamente la caja | Alerta `PagosLatenciaSobreSLO` pendiente antes de que el proveedor se pusiera lento | Ejecutar AC-9 (réplica de lectura para reportes) |
| H4 | Un umbral por minuto sobre pocas transacciones genera falsos positivos (pagos: 3 rechazos en 21 pagos = 14 %) | Alarma de pagos en ALARM sin falla, recalibrada | Evaluar en períodos con volumen suficiente o en porcentaje de ventanas más largas |
| H5 | Logs con retención de 30 días y sin nivel DEBUG en producción: el volumen medido cabe en pocos GB al mes | Métrica `AWS/Logs IncomingBytes` del Log Group | Mantener la retención y no activar DEBUG permanente (decisión de la EP4) |
| H6 | La métrica de visitas agendadas del sitio web sube aunque la agenda no guarde nada: cuenta cualquier `201` como éxito | `visitas_agendadas_sitio_total` frente a `agendamientos_confirmados_total` | Medir el éxito en el sistema que persiste, no en el que llama |

## 7. Conclusiones

El INC-2026-1114 no fue un problema de capacidad. La CPU nunca pasó de 46 %, los health checks
respondieron `200` y el balanceador estuvo en verde las cinco horas. Lo que faltó fue mirar el
negocio: la métrica que habría delatado la agenda silenciosa existía desde antes del incidente y
nadie la leía. La conclusión principal de este plan es que la observabilidad de Andys Motors tiene
que partir desde los resultados que le importan al cliente (una visita guardada, una oportunidad
con dueño, un pago aprobado) y bajar hasta la infraestructura, no al revés.

La simulación lo demostró con datos. La alarma de agenda sonó 1,2 minutos después de encenderse la falla, contra los 3 horas 8 minutos del post-mortem, y las tres fallas principales se detectaron en menos de 2 minutos, sin intervención humana. En el post-mortem la primera señal
la dio un cliente en el mesón de Maipú tres horas después.

Cada herramienta cumple un papel que la otra no cubre. Prometheus y Grafana dan la resolución de
10 segundos, el lenguaje PromQL para aislar la causa y tres vistas para tres audiencias sin costo
por serie. CloudWatch convierte los logs que antes se perdían en archivos locales en métricas
personalizadas, alarmas administradas y un aviso a soporte que no depende de que la instancia de
monitoreo siga viva. El dashboard de Costos y Pérdidas cierra la brecha que el post-mortem marca
como factor contribuyente: durante una hora nadie supo cuánto se estaba perdiendo, y por eso el
problema de pagos se trató como un P3. Con la pérdida en pesos en pantalla, la decisión de
escalar a Nivel 1 se toma en minutos.

La inversión se justifica con holgura. Un año completo de observabilidad cuesta CLP 566.371 (USD 596), lo que equivale a un minuto del incidente. Con la detección medida, el plan habría evitado CLP 131.039.414 (85 % de la pérdida), 231 veces su costo anual: el gasto en AWS deja de ser un costo técnico y pasa a ser un seguro cuyo punto de equilibrio es evitar un solo minuto de una falla como esta al año.

El proceso también dejó aprendizajes que se incorporan al plan. Dos umbrales se recalibraron con la
línea base antes de que el incidente empezara (pagos y disponibilidad), lo que confirma que los
umbrales se validan con datos y no se copian del SLO sin mirar el ruido. Y quedó a la vista un
riesgo que el post-mortem no registró: el proveedor externo de pagos ya consume el presupuesto de
error de disponibilidad en operación normal.

Quedan fuera del alcance técnico de este encargo, pero se recomiendan en la misma línea, las
acciones de proceso del post-mortem: no desplegar en días de campaña (AC-8), mover los reportes de
Marketing a una réplica de lectura (AC-9) y que las pruebas de despliegue verifiquen que el
registro existe en la base de datos y no solo el código `201` (AC-10). Con la alarma de éxito de
agenda, esa última prueba además queda vigilada en producción.

## 8. Estructura del repositorio y reproducción

```text
andys-motors-observabilidad-eft/
├── README.md                         este informe
├── diagrama/                         arquitectura_observabilidad.drawio y .png
├── infraestructura/
│   ├── docker-compose.yml            Prometheus, Grafana y node_exporter (comentado)
│   ├── lanzar_ec2.sh                 grupo de seguridad y EC2 desde CloudShell
│   └── user-data.sh                  arranque automático de la instancia
├── prometheus/
│   ├── prometheus.yml                targets y jobs (comentado)
│   ├── reglas.yml                    SLI, pérdidas en CLP, costo y alertas (comentado)
│   └── consultas_promql.md           consultas para aislar fallas
├── grafana/
│   ├── provisioning/                 data sources Prometheus y CloudWatch, proveedor de dashboards
│   └── dashboards/                   01_infraestructura · 02_negocio · 03_costos_perdidas
├── cloudwatch/
│   ├── amazon-cloudwatch-agent.json  logs de las seis plataformas y métricas de la EC2
│   ├── crear_recursos.sh             filtros, SNS, alarmas, dashboard y etiquetas (comentado)
│   ├── dashboard_unificado.json      dashboard AndysMotors-EFT-Incidente
│   └── README.md                     el JSON del agente explicado clave por clave
├── finops/
│   └── proyeccion_costos.md          supuestos y cálculo de la proyección financiera
└── evidencias/
    ├── dashboards_dinamicos/         infraestructura.gif · negocio.gif · costos_finops.gif
    ├── alarmas_sns/                  correo_alarma.png · correo_ok.png
    ├── bitacora/                     bitácora CSV de la simulación
    └── capturas/                     capturas de consola numeradas
```

Para reproducirlo en un Learner Lab nuevo:

```bash
# 1. En CloudShell: bucket con la configuración de este repositorio
C=$(aws sts get-caller-identity --query Account --output text)
aws s3 mb s3://andysmotors-obs-eft-$C
tar czf observabilidad.tar.gz infraestructura prometheus grafana cloudwatch
aws s3 cp observabilidad.tar.gz s3://andysmotors-obs-eft-$C/

# 2. Grupo de seguridad e instancia (el user data hace el resto en unos 3 minutos)
MI_IP=<tu IP pública> bash infraestructura/lanzar_ec2.sh

# 3. Confirmar el correo de suscripción de SNS y, desde la instancia, lanzar el incidente
cd ~/ADY1103-Activities/Casos/AndysMotors/eft
export ANDYS_ADMIN_TOKEN=andys-lab
nohup python3 scripts/simular_incidente.py --salida ~/evidencias > ~/evidencias/simulacion.log 2>&1 &
```

Grafana queda en `http://<IP>:3000` (lectura sin login) y Prometheus en `http://<IP>:9090`, solo
para la IP indicada. Al terminar: `docker compose --profile todo down` en el entorno del caso,
borrar alarmas, dashboard, tópico y bucket, y terminar la instancia.

## 9. Referencias

Amazon Web Services. (2026). *Amazon CloudWatch pricing*. https://aws.amazon.com/cloudwatch/pricing/

Amazon Web Services. (2026). *Creating metrics from log events using filters*. Amazon CloudWatch Logs User Guide. https://docs.aws.amazon.com/AmazonCloudWatch/latest/logs/MonitoringLogData.html

Amazon Web Services. (2026). *Using math expressions with CloudWatch metrics*. Amazon CloudWatch User Guide. https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/using-metric-math.html

Amazon Web Services. (2026). *Amazon EC2 On-Demand pricing*. https://aws.amazon.com/ec2/pricing/on-demand/

Amazon Web Services. (2026). *Tagging best practices*. AWS Whitepapers. https://docs.aws.amazon.com/whitepapers/latest/tagging-best-practices/tagging-best-practices.html

Beyer, B., Murphy, N. R., Rensin, D. K., Kawahara, K. y Thorne, S. (2018). *The site reliability workbook*. O'Reilly Media.

FinOps Foundation. (2026). *FinOps framework*. https://www.finops.org/framework/

Grafana Labs. (2026). *Provision Grafana*. https://grafana.com/docs/grafana/latest/administration/provisioning/

Prometheus Authors. (2026). *Querying basics*. https://prometheus.io/docs/prometheus/latest/querying/basics/

Prometheus Authors. (2026). *Recording rules*. https://prometheus.io/docs/prometheus/latest/configuration/recording_rules/

Sánchez, A. (2026). *ADY1103-Activities: caso Andys Motors, post-mortem INC-2026-1114 y script de simulación* [Repositorio]. GitHub. https://github.com/asanchezo-duoc/ADY1103-Activities

