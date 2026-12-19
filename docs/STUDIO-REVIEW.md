# Revisión adversarial del estudio · 20 de diciembre de 2026

Se usaron revisores independientes del autor en sesiones distintas por
entregable. Cierre documental significa que el revisor no encontró más
problemas concretos en la ronda final. No sustituye las pruebas de hardware,
accesibilidad ni las sesiones con músicos.

## Casos · `0816672` → `299fcd9` → `3c360ab`

1. Primera ronda: faltaban primera preservación, igualdad de imágenes,
   autoguardado tras interrupción, privacidad del JSON, referencia PCM
   independiente, vuelta impar, notas sin capa e índice perdido.
   Se corrigieron UC05, UC46 y las pruebas transversales 6–10.
2. Segunda: el editor no crea LOOP sin capa. Pasar a una captura sintética
   para LOOP y crear la posición sin capa sólo en STEP.
3. Tercera: cierre aprobado, sin hallazgos pendientes.

## Interfaz · `6495042` → `7eaf1b6` → `dc1a313`

1. Primera ronda: separar cotejo físico de A/B, precisar material parcial,
   prioridad Solo, ritmo y propietario STEP, restaurar foco, sincronizar
   volumen, completar interrupciones móviles y cancelación parcial de lote.
2. Segunda: «Actual» ensanchaba ciertos pasos. Anchura mínima uniforme y
   desplazamiento local del lienzo.
3. Tercera: cierre aprobado tras comprobar las columnas y el acceso al último
   paso en 1440, 1200, 1024, 840 y 360 px. El autor comprobó además foco y
   cambio de capa en el navegador integrado.

## Arquitectura y plan · `7d40630` → `0454e5b`

1. Primera ronda: persistir intención antes de arrancar la CLI, impedir
   carreras entre procesos, hacer repetible la migración y eliminar ciclos
   de aceptación entre U2, U3 y U4. Excluir escritura de móvil explícitamente.
2. Segunda: conservar la aceptación de CLI en U4 además de escritorio.
3. Tercera: verificado el alcance de ambas interfaces. Cierre aprobado sin
   hallazgos pendientes. La implementación se evalúa aparte, por entrega U.
