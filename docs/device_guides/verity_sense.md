# Polar Verity Sense: preparar y conectar

Sensor óptico en el brazo, en directo: lab_protocol_timer lo conecta por Bluetooth y guarda FC, PPG, PPI, aceleración, giroscopio y magnetómetro.

## Una vez, en el ordenador del laboratorio

1. Emparéjalo en Windows: Configuración → Bluetooth y dispositivos → Agregar dispositivo, y acepta («Permitir»). Sin emparejar, lab_protocol_timer recibe solo el pulso, sin aceleración.

## Preparar

1. Carga en su adaptador USB con la lente hacia arriba. El LED dice el nivel: rojo hasta el 9 %, naranja hasta el 29 %, amarillo hasta el 79 %, verde hasta el 99 % y verde fijo cargado. Dura hasta 30 h.
2. Enciéndelo con una pulsación corta. El LED del lado debe estar en **azul** (modo frecuencia cardiaca, el que emite por Bluetooth). Verde es modo grabación y blanco natación: pulsa otra vez hasta que salga azul.
3. Colócalo con su brazalete, ceñido en la parte externa del brazo no dominante, con la lente contra la piel. Nunca en la muñeca.

## Conectar

1. Cierra Polar Flow y Polar Beat (o apaga el Bluetooth) en los móviles que lo tengan emparejado y aleja otros relojes deportivos.
2. En la sala de espera, pulsa **Conectar** junto al Verity Sense y elige la unidad cuyo nombre lleva su número de serie.
3. Si queda en naranja («Conectado sin ACC, PPG…»), sigue el recuadro que sale debajo: falta emparejarlo con Windows, o Windows guarda un emparejamiento que el sensor ya no acepta. Hasta entonces solo llega el pulso.
4. Comprueba en el monitor los chips PPG, PPI, GYRO y MAG y la aceleración, sin avisos de retraso ni de pérdidas.

## Avisos del LED

- Rojo con parpadeo lento: batería baja; rápido: crítica; un destello rojo por segundo: error.
- Se apaga manteniendo pulsado el botón.
