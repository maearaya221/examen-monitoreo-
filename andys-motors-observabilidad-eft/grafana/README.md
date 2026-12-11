# Dashboards de Grafana: qué muestra cada panel

Los tres JSON de esta carpeta se cargan solos al arrancar Grafana (`provisioning/dashboards/dashboards.yml`) y no se pueden editar desde la interfaz: cualquier cambio se hace en el JSON y queda versionado. Como JSON no admite comentarios, cada panel se documenta aquí y además lleva su explicación en la propiedad `description` (ícono ⓘ en Grafana).

Data sources: `prometheus-andys` (Prometheus del stack) y `cloudwatch-andys` (CloudWatch con el rol LabRole). Refresco cada 10 s; zona horaria America/Santiago.

## Andys Motors · 1. Infraestructura (SRE)

Salud técnica de la plataforma: instancia EC2, métricas RED por plataforma, dependencias y balanceador.

| Panel | Tipo | Consulta | Unidad | Umbrales (semáforo) |
|---|---|---|---|---|
| Targets de Prometheus activos (%) | stat | `100 * avg(up)` | percent | red → #EAB839 desde 90 → green desde 100 |
| CPU de la instancia EC2 (%) | gauge | `100 * (1 - avg(rate(node_cpu_seconds_total{mode="idle"}[2m])))` | percent | green → #EAB839 desde 70 → red desde 85 |
| Memoria RAM usada (%) | gauge | `100 * (1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes)` | percent | green → #EAB839 desde 75 → red desde 85 |
| Disco raíz usado (%) | bargauge | `100 * (1 - node_filesystem_avail_bytes{mountpoint="/"} / node_filesystem_size_bytes{mountpoint="/"})` | percent | green → #EAB839 desde 70 → red desde 85 |
| Latencia p95 de Pagos (s) | stat | `andys:http_latencia_p95:5m{servicio="pagos"}` | s | green → #EAB839 desde 2 → red desde 3 |
| Errores 5xx en todas las plataformas (%) | stat | `100 * (sum(rate(http_requests_total{status_code=~"5..",route!~"/health\|/metrics"}[5m])) or vector(0)) / sum(rate(http_requests_total{route!~"/health\|/metrics"}[5m]))` | percent | green → #EAB839 desde 0.5 → red desde 1 |
| Latencia p95 por plataforma (segundos) | timeseries | `histogram_quantile(0.95, sum by (servicio, le) (rate(http_request_duration_seconds_bucket{route!~"/health\|/metrics"}[2m])))` | s | green → #EAB839 desde 2 → red desde 3 |
| Latencia p95 hacia dependencias (segundos) | timeseries | `histogram_quantile(0.95, sum by (servicio, destino, le) (rate(dependencia_request_duration_seconds_bucket[2m])))` | s | green → #EAB839 desde 1 → red desde 3 |
| Tasa de errores 5xx por plataforma (%) | timeseries | `100 * (sum by (servicio) (rate(http_requests_total{status_code=~"5..",route!~"/health\|/metrics"}[2m])) or 0 * sum by (servicio) (rate(http_requests_total{route!~"/health\|/metrics"}[2m]))) / sum by (servicio) (rate(http_requests_total{route!~"/health\|/metrics"}[2m]))` | percent | green → #EAB839 desde 0.5 → red desde 1 |
| Tráfico por plataforma (peticiones/s) | timeseries | `sum by (servicio) (rate(http_requests_total{route!~"/health\|/metrics"}[2m]))` | reqps | — |
| Respuestas del balanceador por backend y código (resp/s) | timeseries | `sum by (proxy, code) (rate(haproxy_backend_http_responses_total{proxy=~"bk_.*", code=~"[2-5]xx"}[2m]))` | reqps | — |
| Estado de los targets (UP / CAÍDO) | state-timeline | `up` | short | red → green desde 1 |
| CPU de cada proceso Node.js (% de un núcleo) | timeseries | `100 * sum by (servicio) (rate(process_cpu_seconds_total{job="plataformas-andys"}[2m]))` | percent | green → #EAB839 desde 70 → red desde 90 |

## Andys Motors · 2. Negocio (Gerencia Comercial)

Agendamientos, oportunidades y pagos en lenguaje ejecutivo, con semáforo según el SLO de éxito de negocio (99 %).

| Panel | Tipo | Consulta | Unidad | Umbrales (semáforo) |
|---|---|---|---|---|
| Visitas agendadas que sí quedaron guardadas (últimos 5 min) | stat | `100 * andys:agenda_exito:ratio_rate5m` | percent | red → #EAB839 desde 98 → green desde 99 |
| Oportunidades con cliente asignado (%) | gauge | `100 * andys:crm_vinculacion:ratio_rate5m` | percent | red → #EAB839 desde 98 → green desde 99 |
| Pagos rechazados o con error (%) | gauge | `100 * andys:pagos_no_aprobados:ratio_rate5m` | percent | green → #EAB839 desde 6 → red desde 10 |
| Monto de reservas aprobado en el período (CLP) | stat | `sum(increase(monto_transado_clp_total[$__range]))` | locale | blue |
| Visitas pedidas por los clientes vs. visitas realmente guardadas (por minuto) | timeseries | `sum(rate(agendamientos_solicitados_total[2m])) * 60`<br>`sum(rate(agendamientos_confirmados_total[2m])) * 60` | short | — |
| Oportunidades creadas vs. oportunidades con cliente (por minuto) | timeseries | `sum(rate(oportunidades_creadas_total[2m])) * 60`<br>`sum(rate(oportunidades_vinculadas_total[2m])) * 60` | short | — |
| Resultado de los pagos en el período | piechart | `sum by (resultado) (increase(pagos_total[$__range]))` | short | — |
| Visitas no guardadas por sucursal (período) | bargauge | `sum by (sucursal) (increase(agendamientos_solicitados_total[$__range])) - sum by (sucursal) (increase(agendamientos_confirmados_total[$__range]))` | short | green → #EAB839 desde 1 → red desde 10 |
| Pagos no aprobados (%) | timeseries | `100 * sum(rate(pagos_total{resultado!="aprobado"}[2m])) / sum(rate(pagos_total[2m]))` | percent | green → #EAB839 desde 6 → red desde 10 |

## Andys Motors · 3. Costos y Pérdidas (Gerencia General y Finanzas)

Pérdida estimada en CLP en tiempo real frente al costo de la plataforma de observabilidad.

| Panel | Tipo | Consulta | Unidad | Umbrales (semáforo) |
|---|---|---|---|---|
| Pérdida estimada en el período (CLP) | stat | `(clamp_min(sum(increase(agendamientos_solicitados_total[$__range])) - sum(increase(agendamientos_confirmados_total[$__range])), 0) * 279720) + (clamp_min(sum(increase(oportunidades_creadas_total[$__range])) - sum(increase(oportunidades_vinculadas_total[$__range])), 0) * 186480) + (clamp_min(sum(increase(pagos_total{resultado!="aprobado"}[$__range])) - 0.04 * sum(increase(pagos_total[$__range])), 0) * 0.22 * 1132200)` | locale | green → #EAB839 desde 1000000 → red desde 5000000 |
| Pérdida por minuto en este momento (CLP/min) | stat | `sum(andys:perdida_clp_por_minuto)` | locale | green → #EAB839 desde 50000 → red desde 200000 |
| Costo mensual de la observabilidad propuesta (USD) | stat | `sum(andys:costo_observabilidad_usd_mes)` | currencyUSD | blue |
| Minutos de incidente que pagan 1 año de observabilidad | stat | `sum(andys:costo_observabilidad_usd_mes) * 12 * 950 / (154843440 / 278)` | m | green → #EAB839 desde 30 → red desde 60 |
| Pérdida por minuto según la causa (CLP por minuto) | timeseries | `andys:perdida_clp_por_minuto` | locale | — |
| ¿Dónde se pierde el dinero? (período) | piechart | `clamp_min(sum(increase(agendamientos_solicitados_total[$__range])) - sum(increase(agendamientos_confirmados_total[$__range])), 0) * 279720`<br>`clamp_min(sum(increase(oportunidades_creadas_total[$__range])) - sum(increase(oportunidades_vinculadas_total[$__range])), 0) * 186480`<br>`clamp_min(sum(increase(pagos_total{resultado!="aprobado"}[$__range])) - 0.04 * sum(increase(pagos_total[$__range])), 0) * 0.22 * 1132200` | locale | — |
| Costo mensual de la observabilidad por componente (USD) | bargauge | `sort_desc(andys:costo_observabilidad_usd_mes)` | currencyUSD | blue |
| Logs ingeridos en CloudWatch (bytes cada 5 min) | timeseries | `CloudWatch AWS/Logs/IncomingBytes {'LogGroupName': '/andysmotors/plataformas'}` | decbytes | — |
