# Portal AMI: mapeo de indicadores y origen de datos

Estado: **borrador v0.1**. Se construyó solo con la documentación compartida (especificación técnica de AMI y capturas del tablero). No se ha visto data real ni se han validado tablas en el datalake.

Fuentes:
- `docs/20260901 Auditoria Medica Integrada - Especificación Técnica.docx.pdf` (texto en `docs/espec_tecnica.txt`)
- `docs/CapturaIndicadoresAM.docx.pdf` (imágenes en `docs/capturas/`)

Leyenda de confianza: **Confirmado** (se ve en la documentación) · **Hipótesis** (inferido, hay que validar) · **Desconocido** (falta información).

---

## 1. Objetivo

Replicar el tablero "Indicadores Avances y Altas" del Tablero de control Auditoría Médica - Red Auna. El flujo previsto es el mismo del portal de devoluciones:

1. AMI y HIS llegan al datalake.
2. Se construye una capa en analytics con dimensiones y hechos.
3. Power BI se conecta directo a analytics.

## 2. Hallazgo principal: la fuente actual del tablero parece ser una hoja de cálculo, no AMI

Las capturas de las páginas 4 y 5 del PDF muestran una Google Sheet llamada **"BELLAVISTA AUDITORIA GENERAL FACTURACION - v08.09.2025"**. Tiene las pestañas `LISTA`, `Médicos`, `CIE10` y `DATOS`, y la hoja `LISTA` tiene 9.857 filas con columnas A a AU. Las columnas resaltadas en amarillo en las capturas coinciden con lo que mide el tablero (médico auditor del avance, fecha y hora del avance, fecha del alta y auditor del alta).

Consecuencias:
- Los datos del tablero (enero a diciembre 2025) pueden venir de un registro manual de los auditores, no de AMI.
- AMI entró en producción el 01/05/2025 (control de cambios, rev. 1) y la Fase 1 el 26/08/2025. Es posible que **AMI no tenga el histórico de enero a agosto 2025**, o que lo tenga con otra calidad.
- El tablero final se tendría que reconstruir sobre AMI y HIS, y hay que definir qué pasa con el histórico de la hoja.

Estado: **Hipótesis**. Se confirma o descarta en la reunión (pregunta P1).

## 3. Contexto del tablero actual

**Portada "Tablero de control Auditoría Médica - Red Auna"** (Power BI). Agrupa los indicadores por Calidad Atención Médica, Facturación Eficiente, Onco Costo Integral y Herramientas de Gestión. Enlaces: Indicadores Concurrencia, Indicadores Devoluciones, Herramienta Paquetes, Herramienta Recupero, Modelo CPM, Herramienta Flawless, Facturación Oportuna, **Indicadores Avances y Altas** (el marcado en las capturas) y Reporte SOAT.

**Alcance de este mapeo:** solo "Indicadores Avances y Altas". Las demás herramientas quedan fuera hasta que se confirme.

**Dato técnico útil:** el informe "Paquetes Quirúrgicos" se conecta a Athena por un DSN ODBC (`SimbaAthena_BI_PRD_AUD_INT`). Ya existe un patrón de consumo desde el datalake para este equipo y se puede replicar.

## 4. Inventario de páginas de "Indicadores Avances y Altas"

El pie del visor indica 4 páginas. Se han visto 3.

| Pág. | Contenido | Estado |
|---|---|---|
| 1 | Reporte Avances: 4 gráficos (Q avances por sede, por mes, por auditor, avances complejos por auditor) | Visto |
| 2 | Reporte Avances: matriz mes, semana y día con hospitalizados al inicio, avances y % | Visto |
| 3 | Altas: Q altas por sede y mes, "Q Avances por Altas" por auditor, "Q Altas Regulares por Auditor" (normales y fuera de hora) | Visto |
| 4 | Sin captura | **Pedir** |

Filtros: Año, Mes, Sede, Auditor. Hay botón "Borrar filtros". Pie de página: "Gerencia de Auditoría Médica - Red Auna". Todas las capturas son del 05/12/2025.

## 5. Indicadores observados

Notación de cada fila: qué se ve, definición probable, grano, origen probable.

### 5.1 Avances

| ID | Indicador | Lo que se ve | Definición probable | Origen probable | Confianza |
|---|---|---|---|---|---|
| IND-01 | Q Avances por sede | Barras horizontales; Delgado 143, Miraflores 70, Vallesur 67, Chiclayo 55, Guardia Civil 30, Bellavista 27, Camino Real 2 (dic-2025, filtro de mes) | Conteo de avances de cuenta realizados en el período, por sede | AMI `EXP_ASIG` (asignaciones tipo avance de cuentas) + sede de `EXP.COD_SEDE` | Hipótesis |
| IND-02 | Q Avances por mes | Barras por mes de 2025 (ene 727, feb 638, mar 675, abr 647, may 734, jun 666, jul 656, ago 649, sep 809, oct 816, nov 729, dic 143 parcial) | Igual que IND-01, agrupado por mes | Igual que IND-01 | Hipótesis |
| IND-03 | Q Avances por auditor | Barras por auditor (nombres de pila; el más alto cerca de 40 en el mes filtrado) | Conteo de avances por el médico auditor del avance | `EXP_ASIG.USUARIO_ID` → `USUARIO`. La hoja usa la columna "MEDICO AUDITOR AVANCE" | Hipótesis |
| IND-04 | Q Avances complejos por auditor | Eje "Q Atenciones Complejas"; el mayor 31 | **Desconocido.** Ver P6 | Posibles: oncológico, cirugía con códigos "QX - 6MM", alta complejidad | Desconocido |
| IND-05 | Hospitalizados al inicio (por día) | En la matriz: "Hospitalizados Inicio: 85" para el 01/12/2025 | Pacientes hospitalizados al inicio del día (censo) | **HIS.** AMI no guarda un censo diario | Hipótesis |
| IND-06 | Avances del día y % de cobertura | Matriz: "Avances: 85 (100 %)" | Avances realizados ese día ÷ hospitalizados al inicio. Puede pasar de 100 % o quedar bajo por altas el mismo día; confirmar | AMI (avances) ÷ HIS (censo) | Hipótesis |

### 5.2 Altas

| ID | Indicador | Lo que se ve | Definición probable | Origen probable | Confianza |
|---|---|---|---|---|---|
| IND-07 | Q Altas por sede | Dic-2025 (Delgado): Delgado 89, Vallesur 47, Chiclayo 23, Bellavista 20, Guardia Civil 20, Miraflores 17, Camino Real 1 | Conteo de altas auditadas por sede | AMI `EXP_ASIG` tipo gestión de altas, estado FINALIZADO | Hipótesis |
| IND-08 | Q Altas por mes | ene 673, feb 627, mar 738, abr 689, may 728, jun 679, jul 708, ago 747, sep 718, oct 745, nov 746, dic 89 | Igual que IND-07, por mes | Igual que IND-07 | Hipótesis |
| IND-09 | "Q Avances por Altas" por auditor | Barras por auditor, con un grupo "(En blanco)" de 35 | Altas por auditor del alta. El título parece un error de rotulado. Ver P7 | `EXP_ASIG.USUARIO_ID` del registro de alta | Hipótesis |
| IND-10 | "Q Altas Regulares por Auditor" | Barras agrupadas: Altas Normales vs Altas Fuera Hora | Altas auditadas dentro y fuera de un horario laboral. **El corte horario no aparece documentado.** Ver P8 | `EXP_ASIG.FECHA_RECEPCION_ALTA` o `FECHA_FIN_REVISION` + regla de horario | Desconocido |

Los títulos de la página 3 dicen "Q Avances por Sede / por Mes" aunque los ejes muestran "Q Altas". Parece copia de plantilla; conviene confirmarlo.

## 6. Columnas de la hoja origen y su posible equivalente

La hoja `LISTA` es la lista de pacientes hospitalizados con las acciones de auditoría. En la reunión hay que obtener el listado completo de A a AU. Solo se vieron algunas columnas:

| Columna de la hoja | Equivalente probable | Fuente |
|---|---|---|
| FECHA ACTUALIZACIÓN | Fecha de corte de la foto diaria (sugiere un archivo que se actualiza a diario) | Proceso de carga |
| SEDE | `EXP.COD_SEDE`; dimensión de sede | AMI y HIS |
| ENCUENTRO | `EXP.EPIS_PK` (identificador del episodio). Confirmar que equivale al "encuentro" de HIS | AMI y HIS |
| NOMBRE DE PACIENTE | `EXP.NOMBRE_PACIENTE` | AMI |
| HISTORIA CLINICA | HIS | HIS |
| HABITACION | HIS | HIS |
| FECHA INGRESO HOSP | HIS | HIS |
| GARANTE O SEGURO, PLAN | HIS (la especificación documenta APIs "Listar garantes" y "Listar planes") | HIS |
| MÉDICO TRATANTE_USUARIO | HIS | HIS |
| Validación | **Desconocido** (valor visto: CORRECTO) | ? |
| MEDICO AUDITOR AVANCE | `EXP_ASIG.USUARIO_ID` → `USUARIO` (tipo avance) | AMI |
| FECHA AUDITORIA AVANCE, HORA DEL AVANCE | `EXP_ASIG.FECHA_FIN_REVISION` (o `FECHA_INI_REVISION`; confirmar cuál) | AMI |
| ESTADO (INTERNADO, ALTA) | Estado del paciente en HIS | HIS |
| FECHA DE RECEPCIÓN, HORA DE INGRESO DEL ALTA | `EXP_ASIG.FECHA_RECEPCION_ALTA` | AMI |
| FECHA AUDITORIA ALTA, AUDITOR DEL ALTA | `EXP_ASIG.FECHA_FIN_REVISION` y `USUARIO_ID` del registro de alta | AMI |
| HORA DE RESPUESTA ALTA | Hora de `FECHA_FIN_REVISION` del alta | AMI |
| TIENE EPICRISIS AL ALTA | `ASIG_DETALLE.EPI_EPICRISIS_ALTA` (booleano) | AMI |
| TIEMPO AUDITORIA ALTA | Respuesta menos recepción del alta (derivado) | Cálculo |
| CODIGOS QX - 6MM | Códigos de prestaciones quirúrgicas. Posible base de "complejos". Ver P6 | HIS o AMI |

Tablas de AMI relacionadas con esta lista (descripciones en `docs/desc.txt`): `AUDIMED_EXP`, `AUDIMED_EXP_ASIG`, `AUDIMED_EXP_PAUSA`, `AUDIMED_ASIG_DETALLE`, `AUDIMED_USUARIO`, `AUDIMED_SEDE`, `AUDIMED_ROL_USUARIO`, `AUDIMED_EVENTO`.

Notas de la especificación que afectan el diseño:
- `EXP_ASIG.TIPO_ASIG` (varchar 2) toma valores como avance de cuentas, gestión de altas, revisión oncológica y revisión no cobertura. **No se documentan los códigos de 2 caracteres** (P3).
- `EXP_ASIG.ESTADO` solo tiene ejemplos (ASIGNADO, EN REVISION, FINALIZADO, "etc.").
- El campo `FECHA_ANULACION_ALTA` existe. Una alta anulada no debería contar como alta (P9).
- Hay tipos de timestamp mezclados con y sin zona horaria. Definir la zona horaria de negocio (Lima).

## 7. Propuesta preliminar del modelo analytics (a validar)

Borrador, solo para tener algo discutible. Los nombres siguen la convención que se use en el portal de devoluciones (por confirmar).

**Dimensiones**
- `dim_fecha`: día, semana, mes, año, día de la semana. La matriz usa "N° semana" y mes (revisar si es semana ISO).
- `dim_sede`: sede conformada entre AMI (`COD_SEDE`) y HIS. Necesita un mapeo de códigos.
- `dim_auditor`: desde `USUARIO` y `ROL_USUARIO` (rol AUD).
- `dim_paciente_encuentro`: atributos de HIS (garante, plan, médico tratante, HC, habitación), si hacen falta en el tablero.

**Hechos**
- `fact_hospitalizados_dia`: una fila por encuentro y día de hospitalización (censo de HIS). Alimenta IND-05 y el denominador de IND-06.
- `fact_auditoria_avance`: una fila por avance de cuentas realizado (de `EXP_ASIG`).
- `fact_auditoria_alta`: una fila por alta auditada, con tiempos, auditor, indicador fuera de hora y epicrisis.

Preguntas abiertas de diseño: si el histórico previo a AMI se carga desde la hoja como snapshot (P1); y si un encuentro puede tener varios avances en un mismo día o varias altas (P10).

## 8. Preguntas para la reunión con el dueño del tablero

**Origen y alcance**
- **P1.** ¿Los datos de este tablero salen hoy de la Google Sheet "AUDITORIA GENERAL FACTURACION" (¿una por sede o una sola?) o de AMI? ¿Desde qué fecha se usa AMI para los avances y las altas? ¿Qué hacemos con el histórico previo?
- **P2.** ¿Qué páginas son el alcance exacto? ¿Se puede compartir la página 4 y la lista completa de campos y filtros? ¿Los demás enlaces de la portada (Concurrencia, Devoluciones, Paquetes, Recupero, CPM, Flawless, Facturación Oportuna, SOAT) quedan fuera?

**Definiciones**
- **P3.** ¿Qué es exactamente un "avance"? ¿Se cuenta por encuentro, por revisión finalizada o por registro en la hoja? ¿Qué campo fija la fecha del avance: inicio o fin de la revisión? ¿Un encuentro puede tener varios avances en el mismo día o durante la hospitalización?
- **P4.** ¿Cómo se calcula "Hospitalizados Inicio"? ¿A qué hora se toma el corte (00:00, 06:00 u otro)? ¿Incluye emergencia, UCI, oncológicos y observación? ¿Se excluyen los que ingresan ese día?
- **P5.** ¿El % de avance es avances del día ÷ hospitalizados al inicio? ¿Qué pasa cuando el resultado supera 100 % (altas el mismo día, ingresos nuevos)? ¿Se espera que lleguen al 100 %? En la captura del 05/12 el 03/12 muestra 10 % y el 04/12 22 %. ¿Es información incompleta del día de corte o un valor real?
- **P6.** ¿Qué es un avance o atención "complejo"? ¿Es oncológico, cirugía (códigos "QX - 6MM"), alta complejidad, monto o estancia por encima de un umbral, u otra regla? ¿La regla está en la hoja, en una fórmula o la decide el auditor?
- **P7.** El gráfico "Q Avances por Altas": ¿qué mide realmente? ¿Cuál es el significado de "(En blanco)" (35 en diciembre)? ¿Son altas sin auditor asignado, altas auditadas por sistema o datos faltantes?
- **P8.** ¿Qué es un alta "fuera de hora"? ¿Cuál es el horario normal por sede y día? ¿Se mide con la hora de recepción del alta, la hora de respuesta o la hora de la auditoría? ¿Hay feriados?
- **P9.** ¿Las altas anuladas o reabiertas cuentan? ¿Qué se hace cuando un paciente vuelve a internarse?
- **P10.** ¿Se cuenta una sola alta por encuentro? ¿Qué pasa con traslados entre sedes?

**Datos y reglas operativas**
- **P11.** ¿Cuántos auditores hay por sede y quién los administra? ¿Hay auditores que cubren varias sedes? ¿Cómo se registran los auditores que no figuran en AMI (por ejemplo, nombres de pila que se repiten)?
- **P12.** La columna "Validación" (valor CORRECTO): ¿qué valida y quién la llena? ¿Se usa en algún indicador?
- **P13.** ¿Quién mantiene las pestañas `Médicos`, `CIE10` y `DATOS`? ¿Alguna de ellas alimenta el tablero?
- **P14.** ¿Qué frecuencia de actualización espera el negocio (diaria, varias veces al día)? ¿A qué hora se consulta el tablero?
- **P15.** ¿Quién usa el tablero y a qué nivel (gerencia, jefes de sede, auditores)? ¿Hay seguridad por sede o auditor?
- **P16.** ¿Hay otros indicadores del tablero que necesiten Avances y Altas como insumo (por ejemplo, Facturación Oportuna o Concurrencia)?

## 9. Preguntas para el equipo de AMI/EVOL y de HIS

**AMI**
- **A1.** Lista de valores de `EXP_ASIG.TIPO_ASIG` y `ESTADO`, con su significado. Aclarar el campo que usa la web para "avance finalizado".
- **A2.** ¿Qué tabla o proceso crea el expediente `EXP`? ¿Se carga a diario desde HIS ("Listar pendientes de asignar")? ¿Se guardan los expedientes de pacientes que no se auditaron?
- **A3.** ¿Cómo se identifica el rol de auditor en `ROL_USUARIO`? ¿Cómo se relaciona `USUARIO` con el usuario de HIS (para unir con HIS)?
- **A4.** ¿La regla "fuera de hora" o el horario de auditoría está parametrizado (por ejemplo en `DICCIONARIO_CONST`)?
- **A5.** ¿Hay datos históricos antes del 01/05/2025? ¿Se migraron desde la hoja?
- **A6.** Zona horaria de los timestamps y qué columnas de fecha se actualizan en la migración a Aurora.
- **A7.** ¿Qué tablas del esquema `AMI` se replican al datalake y con qué frecuencia? ¿Hay datos sensibles que se deban enmascarar (nombre de paciente)?

**HIS**
- **H1.** Tabla y campos del censo de hospitalizados por día (ingreso, alta, sede, habitación, estado) y cómo reconstruir "hospitalizados al inicio" para días pasados.
- **H2.** Equivalencia entre `EPIS_PK` de AMI y el "encuentro" de HIS. ¿Qué llave une ambos mundos?
- **H3.** Tablas y campos de garante, plan, médico tratante, historia clínica y habitación.
- **H4.** Tabla de sedes y sus códigos. Mapeo con `COD_SEDE` de AMI.
- **H5.** Fecha y hora de alta médica y de alta administrativa en HIS (para comparar con "recepción del alta").
- **H6.** Si aplica "complejo": campos de diagnóstico, cirugía y prestaciones.

## 10. Observaciones sobre calidad y riesgo de datos

- **Datos sensibles.** Hay nombre de paciente, historia clínica y diagnósticos. Definir si el tablero necesita datos identificables o solo agregados.
- **Credenciales en la especificación.** El PDF contiene contraseñas de bases de datos y de un servicio. No se copian a este archivo. Avisar al equipo para rotarlas.
- **Campos en texto.** En `ASIG_DETALLE`, montos y días de estancia son `text`. No afecta a este tablero, pero sí a otros.
- **Cambios de modelo.** La especificación indica que algunos campos escalares se reemplazaron por tablas (por ejemplo `DETER_COMP`, `CORTE_DETALLE`). El histórico puede tener estructura distinta según la fecha.

## 11. Próximos pasos

1. Reunión con el dueño del tablero: P1 a P16 (prioridad P1, P3 a P8).
2. Pedir la página 4 del tablero y el listado completo de columnas de la hoja `LISTA`.
3. Enviar A1 a A7 y H1 a H6 a los equipos de AMI y HIS.
4. Cuando haya acceso a datos: validar conteos del tablero (por ejemplo, avances de dic-2025 por sede) contra AMI y HIS.
5. Cerrar el modelo de dimensiones y hechos y las medidas de Power BI.
