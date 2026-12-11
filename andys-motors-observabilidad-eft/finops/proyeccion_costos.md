# Proyección de costos de la observabilidad y relación costo/beneficio

Precios de lista de us-east-1, tipo de cambio de referencia del post-mortem (1 USD = CLP 950).

## Costo mensual

| Componente | Cálculo | USD/mes | Componente (etiqueta) |
|---|---|---|---|
| EC2 t3.medium dedicada a Prometheus y Grafana | 0,0416 USD/h × 730 h | USD 30,37 | `computo-monitoreo` |
| EBS gp3 50 GiB para la TSDB (15 días de retención) | 50 GiB × 0,08 USD | USD 4,00 | `computo-monitoreo` |
| CloudWatch Logs, ingesta | 10,29 GB × 0,50 USD | USD 5,14 | `logs-centralizados` |
| CloudWatch Logs, almacenamiento 30 días | 10,29 GB × 0,03 USD | USD 0,31 | `logs-centralizados` |
| Métricas personalizadas (14 de filtros + 2 del agente) | 16 × 0,30 USD | USD 4,80 | `alertamiento` |
| Alarmas (7 métricas en 4 alarmas) | 7 × 0,10 USD | USD 0,70 | `alertamiento` |
| Dashboard unificado de CloudWatch | 1 × 3,00 USD | USD 3,00 | `logs-centralizados` |
| Logs Insights (~100 GB escaneados al mes) | 100 GB × 0,005 USD | USD 0,50 | `logs-centralizados` |
| API de CloudWatch desde Grafana (GetMetricData) | ~86.400 consultas × 0,01 USD / 1.000 | USD 0,86 | `computo-monitoreo` |
| SNS por correo | primeras 1.000 notificaciones sin costo | USD 0,00 | `notificacion` |
| **Total mensual** | | **USD 49,68** | |
| **Total anual** | | **USD 596,18 ≈ CLP 566.371** | |

La simulación ingirió 30,0 MB de logs en 1,00 horas, es decir 30,0 MB por hora con el tráfico del generador (15,0 peticiones por segundo en promedio). Ese tráfico es varias veces mayor que el real: el 14 de noviembre Pagos procesó 412 pagos en 2 h 40 min (unos 2,6 por minuto) y la simulación procesó unos 25 por minuto. Aun así, la proyección asume el volumen de la simulación durante las 300 horas comerciales del mes y un 10 % fuera de horario (343 horas equivalentes, 10,29 GB al mes). Es un escenario deliberadamente conservador: si el tráfico real es menor, el costo baja.

## Costo/beneficio frente al INC-2026-1114

El post-mortem valoriza el incidente en CLP 154.843.440 en 278 minutos de degradación, un promedio de CLP 556.991 por minuto. El modelo de beneficio es simple y explícito: la pérdida de cada causa es proporcional a cuánto tiempo estuvo activa. Con el plan, cada falla dura su tiempo de detección medido en la simulación más 30 minutos de respuesta (los 15 minutos de MTTA que registró el post-mortem y 15 minutos para el rollback, reactivar la vinculación o escalar al proveedor).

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

Aunque la respuesta tarde el doble (60 minutos en vez de 30), la pérdida evitada sigue siendo de CLP 99.157.681 solo en ventas, cientos de veces el costo anual. Dicho en términos de gerencia: el sistema se paga con el primer minuto que acorta de un incidente de Nivel 1, y en el INC-2026-1114 habría acortado más de cuatro horas.
