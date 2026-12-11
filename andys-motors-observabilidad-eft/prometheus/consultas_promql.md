# Consultas PromQL para aislar fallas del INC-2026-1114

Cada consulta responde una pregunta que el 14 de noviembre nadie pudo contestar. Todas usan
`rate()` sobre contadores (nunca el valor bruto, que solo crece) y agregan con `sum by` **antes**
de calcular percentiles, que es la forma correcta de combinar histogramas. Se excluyen `/health`
y `/metrics` porque no son tráfico de clientes. La evidencia de cada una está en
`evidencias/capturas/` (ejecución en Prometheus o en Grafana Explore durante la simulación).

| # | Falla que aísla | Consulta | Lectura |
|---|---|---|---|
| Q1 | Plataforma que rompe el SLO de latencia (`db_lenta`, `gateway_lento`) | ver abajo | Devuelve solo las plataformas con p95 sobre 2 s |
| Q2 | Dependencia que provoca la lentitud (proveedor externo o base de datos) | ver abajo | Separa "Pagos está lento" de "el proveedor tiene lento a Pagos" |
| Q3 | Plataforma que consume el presupuesto de error de disponibilidad | ver abajo | Top 3 de plataformas por % de 5xx |
| Q4 | Descartar la CPU como causa (correlación) | ver abajo | CPU de la EC2 frente a la latencia p95 de Pagos |
| Q5 | Falla silenciosa sin síntoma técnico (`agenda_silenciosa`) | ver abajo | Brecha entre solicitados y confirmados |
| Q6 | Target caído o lectura degradada | ver abajo | Disponibilidad del scrape en 5 min |

## Q1. Plataformas con p95 sobre el SLO de 2 s

```promql
histogram_quantile(0.95,
  sum by (servicio, le) (
    rate(http_request_duration_seconds_bucket{route!~"/health|/metrics"}[5m])
  )
) > 2
```

- `rate(...[5m])` convierte cada bucket acumulado en peticiones por segundo.
- `sum by (servicio, le)` junta todas las rutas de una plataforma y conserva `le`, que es lo que
  necesita `histogram_quantile`.
- El filtro `> 2` deja en el resultado **solo** las plataformas que rompen el SLO. Con `db_lenta`
  aparecen stock, agenda, CRM y pagos a la vez, lo que apunta a la base de datos compartida.
- Versión precalculada: `andys:http_latencia_p95:5m > 2` (regla de registro).

## Q2. Latencia p95 de cada dependencia

```promql
histogram_quantile(0.95,
  sum by (servicio, destino, le) (
    rate(dependencia_request_duration_seconds_bucket[5m])
  )
)
```

- Mide lo que **espera** cada plataforma de otra. Con `gateway_lento`, la serie
  `pagos → gateway-externo` pasa de ~0,25 s a más de 3 s, mientras la CPU no cambia: la causa está
  en el proveedor, no en la infraestructura propia. Es la consulta que habría evitado tratar el
  problema como un ticket P3.

## Q3. Top 3 de plataformas por tasa de error 5xx

```promql
topk(3,
  sum by (servicio) (rate(http_requests_total{status_code=~"5..", route!~"/health|/metrics"}[5m]))
  /
  sum by (servicio) (rate(http_requests_total{route!~"/health|/metrics"}[5m]))
)
```

- Proporción, no conteo: es comparable con el SLO de disponibilidad (99,5 % → 0,5 % de error) sin
  importar cuánto tráfico tenga cada plataforma.
- `topk(3, …)` ordena y limita: en una sala de crisis interesa dónde mirar primero.

## Q4. CPU de la instancia vs. latencia de Pagos

```promql
100 * (1 - avg(rate(node_cpu_seconds_total{mode="idle"}[5m])))
```
```promql
andys:http_latencia_p95:5m{servicio="pagos"}
```

- Graficadas juntas muestran que la latencia de Pagos se dispara con la CPU bajo 50 %. Por eso
  la única alarma que existía (CPU > 80 %) nunca se disparó.

## Q5. Agendamientos que el cliente cree confirmados y no existen (por minuto)

```promql
(
  sum(rate(agendamientos_solicitados_total[2m]))
  -
  sum(rate(agendamientos_confirmados_total[2m]))
) * 60
```

- Con `agenda_silenciosa` la API responde 201 en ~30 ms y sin errores: ninguna métrica técnica
  cambia. Esta resta es la única señal, y multiplicada por CLP 279.720 se convierte en la pérdida
  por minuto del dashboard de Costos.

## Q6. Disponibilidad del scrape por target

```promql
avg_over_time(up[5m]) < 1
```

- Detecta targets que fallan de forma intermitente (no solo los que están caídos ahora).

## Reglas de registro usadas por los dashboards

| Serie | Qué guarda |
|---|---|
| `andys:http_errores_5xx:ratio_rate5m` | Proporción de 5xx por plataforma |
| `andys:http_latencia_p95:5m` | p95 por plataforma |
| `andys:dependencia_latencia_p95:5m` | p95 por dependencia |
| `andys:agenda_exito:ratio_rate5m` | Agendamientos confirmados / solicitados |
| `andys:crm_vinculacion:ratio_rate5m` | Oportunidades vinculadas / creadas |
| `andys:pagos_no_aprobados:ratio_rate5m` | Pagos no aprobados / total |
| `andys:perdida_clp_por_minuto{causa}` | Pérdida en CLP por minuto (agenda, crm, pagos) |
| `andys:costo_observabilidad_usd_mes{componente}` | Proyección mensual de la observabilidad |
