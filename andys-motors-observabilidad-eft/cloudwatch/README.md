# CloudWatch: logs centralizados, métrica personalizada y alarma

JSON no admite comentarios, así que `amazon-cloudwatch-agent.json` se documenta aquí, clave por
clave. El resto de los archivos de esta carpeta (`crear_recursos.sh`) está comentado en línea.

## amazon-cloudwatch-agent.json

| Clave | Valor | Por qué |
|---|---|---|
| `agent.metrics_collection_interval` | `60` | Métricas del sistema cada 60 s: resolución estándar, sin el recargo de alta resolución |
| `agent.run_as_user` | `root` | Los logs de `/var/log/andysmotors/` los escribe Docker como root |
| `agent.logfile` | `/opt/aws/.../amazon-cloudwatch-agent.log` | Bitácora del propio agente, para diagnosticar envíos fallidos |
| `logs.logs_collected.files.collect_list[]` | 6 entradas | Una por plataforma: web, stock, agenda, crm, pagos y gateway |
| `file_path` | `/var/log/andysmotors/<plataforma>.log` | Carpeta que el compose del caso monta desde cada contenedor |
| `log_group_name` | `/andysmotors/plataformas` | **Un solo Log Group** para las seis: los filtros métricos y Logs Insights consultan todo junto y se paga una sola política de retención |
| `log_stream_name` | `<plataforma>` | Un Log Stream por plataforma: se filtra por origen sin parsear el contenido |
| `retention_in_days` | `30` | La ventana de los SLO es mensual; un grupo que nunca expira crece sin límite (hallazgo de costo de la EP4) |
| `timezone` | `UTC` | Las marcas `ts` de los JSON ya vienen en UTC |
| `logs.force_flush_interval` | `5` | Envía cada 5 s: la alarma no espera a que se llene un lote |
| `metrics.namespace` | `CWAgent` | Namespace estándar del agente |
| `metrics.append_dimensions.InstanceId` | `${aws:InstanceId}` | Una sola instancia; no se agrega más cardinalidad que esta |
| `metrics_collected.mem` | `mem_used_percent` | RAM, que EC2 no mide por defecto |
| `metrics_collected.disk` | `used_percent` de `/` | Disco raíz; `drop_device` evita una serie por nombre de dispositivo |

## Del log a la alarma (trazabilidad de la métrica personalizada)

```
agenda-api (contenedor)                                     CloudWatch
  logger.warn("agendamiento descartado sin persistir")
     │  JSON en /var/log/andysmotors/agenda.log
     ▼
CloudWatch Agent (cada 5 s) ──► Log Group /andysmotors/plataformas · stream "agenda"
                                   │  filtro métrico AgendamientosDescartados
                                   │  { $.mensaje = "agendamiento descartado sin persistir" }
                                   ▼
                                Métrica AndysMotors/AgendamientosDescartados (Sum, 1 min)
                                Métrica AndysMotors/AgendaSolicitudes        (Sum, 1 min)
                                   │  Metric Math e1 = 100*(m1-m2)/m1
                                   ▼
                                Alarma AndysMotors-Agenda-ExitoBajoSLO  (e1 < 99 en 2 de 3 min)
                                   │  acción ALARM / OK
                                   ▼
                                SNS andysmotors-soporte-n1 ──► correo a soporte
```

## Filtros métricos (namespace AndysMotors)

| Métrica | Patrón | Valor |
|---|---|---|
| `AgendaSolicitudes` | `{ ($.servicio = "agenda") && ($.mensaje = "peticion atendida") && ($.metodo = "POST") && ($.ruta = "/api/agendamientos") }` | 1 (default 0) |
| `AgendamientosDescartados` | `{ $.mensaje = "agendamiento descartado sin persistir" }` | 1 (default 0) |
| `AgendamientosDescartadosPorSucursal` | igual al anterior, dimensión `Sucursal = $.sucursal` | 1 |
| `CRMOportunidadesCreadas` | `{ ($.servicio = "crm") && ... && ($.ruta = "/api/oportunidades") }` | 1 (default 0) |
| `CRMOportunidadesSinCliente` | `{ $.mensaje = "oportunidad creada sin cliente asociado" }` | 1 (default 0) |
| `PagosTotales` | `{ ($.servicio = "pagos") && ... && ($.ruta = "/api/pagos") }` | 1 (default 0) |
| `PagosNoAprobados` | igual al anterior `&& ($.status != 201)` | 1 (default 0) |
| `PagosLatenciaMs` | igual a `PagosTotales` | `$.duracion_ms` (ms) |
| `ErroresDependencia` | timeout, error de red o error del proveedor | 1 (default 0) |
| `Errores5xx` | `{ ($.mensaje = "peticion atendida") && ($.status >= 500) }` | 1 (default 0) |

No se usa el evento `"escenario de falla modificado"`: es una señal de administración del
laboratorio y no existiría en un incidente real.

## Alarmas

| Alarma | Condición | Fundamento |
|---|---|---|
| `AndysMotors-Agenda-ExitoBajoSLO` | `100*(solicitudes - descartados)/solicitudes < 99` en 2 de 3 min | SLO de éxito de negocio 99 % (SLA 98 %) |
| `AndysMotors-CRM-OportunidadesSinCliente` | `% sin cliente > 1` en 2 de 3 min | Mismo SLO de éxito de negocio aplicado al CRM |
| `AndysMotors-Pagos-NoAprobadosAnomalo` | `% no aprobados > 15` en 2 períodos seguidos de 2 min | 3,75 veces el 4 % de rechazo normal; períodos de 2 min para que cada evaluación tenga ~46 pagos (calibrado tras un falso positivo en la línea base) |
| `AndysMotors-Pagos-LatenciaP95SobreSLO` | `p95(PagosLatenciaMs) > 2000` en 2 de 3 min | SLO de latencia 2 s (SLA 3 s) |

"2 de 3 minutos" filtra un minuto aislado con pocas transacciones y mantiene la detección bajo
3 minutos. Los umbrales son proporciones: si Andys Motors abre más sucursales el volumen crece,
pero el porcentaje sigue siendo comparable con el SLO y la alarma no queda en ALARM permanente.
