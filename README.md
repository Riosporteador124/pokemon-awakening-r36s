<h1 align="center">Pokémon Awakening</h1>
<p align="center"><strong>Port por Dani · R36S</strong><br>PC · En pruebas · FPS pendientes</p>
<p align="center">
  <a href="https://github.com/Riosporteador124/pokemon-awakening-r36s/releases/tag/r36s-2026-12-23"><img src="pokemon-awakening.webp" width="760" alt="Pokémon Awakening · Dani"></a>
</p>
<p align="center">
  <a href="https://github.com/Riosporteador124/pokemon-awakening-r36s/releases/download/r36s-2026-12-23/pokemon-awakening-r36s.zip"><img src="https://img.shields.io/badge/Descargar_port-ZIP-c81f35?style=for-the-badge" alt="Descargar port en ZIP"></a>
  <a href="https://riosporteador124.github.io/ports-by-dani/#ports"><img src="https://img.shields.io/badge/Ports_by_Dani-Catálogo-24292f?style=for-the-badge" alt="Catálogo de Ports by Dani"></a>
</p>
<p align="center"><a href="#instalación">Instalación</a> · <a href="#controles">Controles</a> · <a href="#si-no-arranca">Ayuda</a> · <a href="https://github.com/Riosporteador124/pokemon-awakening-r36s/releases/tag/r36s-2026-12-23">Ver release</a></p>

**Sistemas compatibles según Dani** · dArkOSClone · ArkOSClone · dArkOSRE · dArkOSEN · DavOS

[SHA-256](SHA256SUMS.txt)

> **Antes de empezar** · Guarda una copia del fangame en tu PC. Tras verificar la preparación, la consola elimina los archivos de instalación usados en gamedata. Conserva userdata para mantener tus partidas. El ZIP del port no incluye el juego.

Descarga el fangame desde [página del proyecto](https://pokemonawakening.blogspot.com/p/descarga-del-juego.html).

**Versión requerida** · v1.1 SPA para Windows

**Probado por Dani en dArkOSRE, dArkOSClone, dArkOSEN y ArkOSClone.**

**Rendimiento en R36S** · Buen rendimiento según las pruebas de Dani. Mantén R1 para acelerar el juego.

## Código del port

[Explorar el código en GitHub](src/) · [Pokémon Awakening.sh](src/Pok%C3%A9mon%20Awakening.sh)

Los scripts de Python preparan los recursos. Las extensiones de Ruby en game/ports gestionan los controles, el audio, los textos y el contador de FPS.

- [fps_hud.rb](src/awakening/game/ports/fps_hud.rb)
- [frame_opt.rb](src/awakening/game/ports/frame_opt.rb)
- [pad_names.rb](src/awakening/game/ports/pad_names.rb)
- [port_clocks.py](src/awakening/port_clocks.py)
- [prepare_rgss.py](src/awakening/prepare_rgss.py)
- [portcompat.sh](src/awakening/setup/portcompat.sh)

La carpeta `src/` reúne los archivos de código disponibles en el paquete de distribución. Es una publicación parcial. Faltan componentes para recompilar el port completo desde cero. Para jugar, descarga el ZIP de [Releases](https://github.com/Riosporteador124/pokemon-awakening-r36s/releases/latest) y usa tu propia copia del juego.

## Instalación

1. Extrae pokemon-awakening-r36s.zip en ports/ de la microSD. Deja Pokémon Awakening.sh junto a la carpeta awakening/.
2. Copia el ZIP, RAR, 7Z o la carpeta original del fangame en ports/awakening/gamedata/. No coloques ahí el ZIP del port.
3. Abre Ports → Pokémon Awakening. Espera a que termine la preparación de gráficos, sonido y archivos. Select + Start cancela la preparación. Abre el port de nuevo para continuar.
4. Los siguientes arranques reutilizan los recursos preparados. Respalda awakening/userdata/ antes de actualizar.

## Controles

- R1 mantenido · acelerar
- R3 · mostrar u ocultar los FPS
- Select + Start durante la preparación · cancelar y poder reanudar

## Cómo se adaptó

El juego de RPG Maker XP usa mkxp-z y RGSS en ARM32. El preparador ARM64 localiza los datos, aplica los ajustes del port y procesa los gráficos y el sonido. El firmware debe admitir ejecución y gráficos ARM32 además del preparador ARM64.

## Si no arranca

Verifica la versión del fangame y el soporte ARM32 del firmware. Si copias archivos sueltos, incluye `Game.ini` y las carpetas `Data`, `Graphics`, `Audio` y `Fonts`. El preparador también reconoce `Game.rgssad`. Esta revisión está en pruebas.

**Respaldo** · Aunque el LEEME interno dice que se conservan los originales, el preparador de consola incluye una limpieza después de la verificación. Usa siempre una copia en la microSD. Al instalar ambos fangames, sus guías y herramientas de Windows tienen nombres comunes en la raíz del ZIP. Guarda cada paquete por separado en tu PC.

## Créditos y licencias

Port para Linux ARM por **Dani**. Los derechos del juego y sus recursos corresponden a sus autores. Cada componente de terceros conserva su licencia. Consulta los avisos incluidos en la descarga.
