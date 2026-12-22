# ABI móvil

El contrato nativo está en `include/fm1.h`. Los símbolos `fm1_v1_*`
permanecen estables; la biblioteca se llama `g1_core`. El cliente Dart
está en `mobile/lib/abi.dart`. El adaptador verifica la copia completa
antes de producir un proyecto `G1W1`. El editor comprueba el SHA-256 de
estado, selección opcional de sonido y registro musical y su coherencia
con la representación musical.

`cargo test --all-features` ejecuta las pruebas de integración. Para el
transporte USB móvil consulta [MOBILE-G1.md](MOBILE-G1.md).
