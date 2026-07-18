# Auditoría de las fuentes originales

Fecha de corte: 18 de julio de 2026.

## Conclusión

La instalación antigua quedó partida entre varias rutas, por lo que sus accesos
directos y el despliegue no son una base fiable para migrar. Sin embargo, el
contenido Git recuperado sí permite fijar una línea base íntegra del cliente y
del servidor 0.4.1. No se ha borrado ni movido ningún original.

La auditoría reproducible pasa 81 de 81 comprobaciones obligatorias. Las seis
variantes de City1/City2 están presentes, sus metadatos de cliente y servidor
coinciden y las 281 referencias directas de objetos se pueden resolver. Hay
cuatro avisos conocidos: dos alias provisionales y discrepancias de borde en A3
y B3. MSE, MDE y las cargas runtime de SPT ya están recorridas; falta
validar por lote el contenido interno de GR2. Dos fixtures GR2 estáticos ya se
han descomprimido y renderizado en Godot, pero actores y animaciones siguen
fuera de esa prueba.

## Qué se encontró instalado

| Ruta | Estado observado |
|---|---|
| /var/mnt/games/Metin2 test | Unos 4,2 GB. Contiene los packs descomprimidos del cliente y los objetos Git, pero no una raíz Git operativa completa. |
| /var/mnt/games/Metin2/Metin2 test | Unos 22 MB. Contiene la raíz e índice Git, ejecutables y parte del despliegue, pero no el árbol pesado. |
| /var/home/enrique/.local/share/Trash/files/Metin2 test/metin2-deploy | Restos del despliegue y de MariaDB; no se consideran una copia íntegra ni una fuente canónica. |
| /var/mnt/games/metin2-buildvm | VM de construcción de Windows de unos 31 GB empleada para compilar el cliente antiguo. |
| /var/home/enrique/.local/share/metin2-prefix | Prefijo Wine del cliente antiguo. |

Los lanzadores del escritorio apuntan a
/var/home/enrique/Escritorio/Metin2 test, ruta que ya no existe. Por eso no
demuestran que falte código: demuestran que el montaje operativo quedó roto.

Docker conserva las imágenes del servidor, web y base de datos, pero no había
contenedores Metin2 activos durante esta auditoría. La imagen del servidor
incluye gamefiles y mapas, no sustituye al repositorio C++ del servidor.

## Fuentes canónicas reconstruidas

| Componente | Ruta | Commit fijado | Resultado |
|---|---|---|---|
| Cliente, código y assets | /var/mnt/games/Metin2/source/client-0.4.1 | bb19e9abda71c4545d35a3f9bf8cfedf3ce3c7b7 | 56.037 ficheros versionados, ninguno ausente o modificado, fsck limpio |
| Servidor y gamefiles | /var/mnt/games/Metin2/source/server-0.4.1 | 7ee9c84bd348b94326aeaa7d6bbb2c8c6ca34318 | Repositorio limpio en la etiqueta 0.4.1, con código y los seis mapas en alcance |

El cliente canónico se reconstruyó combinando de forma no destructiva la raíz
Git y los objetos existentes. Los 25 ficheros versionados que faltaban en la
copia partida —documentación y SDK heredados de Granny, Miles, SpeedTree y
DirectX— se restauraron desde los propios objetos Git. La copia usa reflinks de
Btrfs: su tamaño lógico es de unos 4,2 GB, pero el espacio exclusivo añadido fue
de unos 7 MiB en el momento de crearla.

## City1 y City2

Un sector de terreno tiene 128 por 128 celdas. CELLSCALE vale 200 unidades
Metin2, es decir, 2 metros, de modo que cada sector abarca 256 por 256 metros.

| Reino | Ciudad | ID | Mapa | Cuadrícula | Dimensión | Base Metin2 | Sectores | Objetos |
|---|---:|---:|---|---:|---:|---:|---:|---:|
| Shinsoo | 1 | 1 | metin2_map_a1 | 4×5 | 1.024×1.280 m | 409600, 896000 | 20 | 975 |
| Shinsoo | 2 | 3 | metin2_map_a3 | 4×4 | 1.024×1.024 m | 307200, 819200 | 16 | 1.082 |
| Chunjo | 1 | 21 | metin2_map_b1 | 4×5 | 1.024×1.280 m | 0, 102400 | 20 | 1.213 |
| Chunjo | 2 | 23 | metin2_map_b3 | 4×4 | 1.024×1.024 m | 102400, 204800 | 16 | 988 |
| Jinno | 1 | 41 | metin2_map_c1 | 4×5 | 1.024×1.280 m | 921600, 204800 | 20 | 871 |
| Jinno | 2 | 43 | metin2_map_c3 | 4×4 | 1.024×1.024 m | 819200, 204800 | 16 | 578 |

Resultado conjunto:

- 108 sectores presentes (20+16 por reino), sin huecos en las cuadrículas;
- los diez ficheros nucleares de cada sector están presentes;
- cabeceras y tamaños de height.raw, attr.atr, tile.raw, water.wtr,
  shadowmap.raw y los DDS validados;
- A1, B1, C1 y C3 tienen alturas idénticas en todos sus bordes; A3 conserva 7
  muestras distintas en un borde y B3 conserva 13 en dos bordes;
- Setting.txt del servidor y setting.txt del cliente coinciden en escala,
  tamaño, base, texturas y ambiente;
- los IDs de mapa del servidor son 1, 3, 21, 23, 41 y 43;
- cada mapa contiene Town, server_attr y las tablas boss, npc, regen y stone;
- 5.707 instancias usan 281 CRC únicos, todos resueltos de manera unívoca en
  un catálogo de 1.328 propiedades con CRC.

Las referencias directas resueltas son 241 GR2, 32 SPT y 8 MSE. Al deduplicar
son 238 GR2, 31 SPT y 8 MSE. Los 238 GR2 pertenecen a la misma familia
little-endian de 32 bits, versión 6 y ocho secciones; sus 5.720.698 bytes pasan
la inspección estructural. El spike local con Granny 2.4.0.10 ya abre un prop y
un edificio representativos; los otros 236 aún no se han validado internamente
por lote. Dos propiedades referencian las rutas coreanas antiguas:

| Ruta declarada | Alias provisional existente |
|---|---|
| ymir work/zone/공용/hay_01.gr2 | ymir work/zone/b/obj/hay_01.gr2 |
| ymir work/zone/공용/hay_02.gr2 | ymir work/zone/b/obj/hay_02.gr2 |

El alias evita perder el objeto, pero no se considerará definitivo hasta
comparar geometría, materiales y colocación con el cliente de referencia.

### Discrepancias originales de altura

El conversor compara las 129 muestras compartidas de cada pareja de sectores.
Encontró 20 diferencias de origen:

| Mapa | Muestras | Bordes afectados | Máximo RAW | Máximo físico |
|---|---:|---:|---:|---:|
| metin2_map_a3 | 7 | 1 | 51 | 0,255 m |
| metin2_map_b3 | 13 | 2 | 49 | 0,245 m |

Los R16 por sector conservan ambos valores. El atlas combinado usa de forma
provisional el sector anterior en orden X/Y y registra cada elección en el
manifiesto. Esa política no se aprobará como corrección definitiva hasta
comparar los tres bordes en el cliente original.

## Qué garantiza y qué no garantiza esta auditoría

Garantiza que los inputs fijados y el primer conjunto de mapas son
reproducibles, y que sus referencias directas están presentes. El grafo
transitivo conocido contiene 303 assets y 403 enlaces. Las dependencias de los
ocho MSE, cuatro MDE y 31 SPT se resuelven sin ausencias obligatorias. Los ocho
MSS implícitos no existen, pero el cliente heredado los trata como audio
opcional. No garantiza todavía:

- que cada GR2, SPT o MSE pueda convertirse legal y técnicamente;
- que todas sus texturas, animaciones, partículas y sonidos anidados existan;
- que la base de datos antigua de la papelera esté íntegra;
- que el cliente o servidor heredado sea seguro para exponerlo a Internet;
- que el contenido tenga derechos suficientes para redistribuir una build.

El README del servidor advierte que parte de los exploits públicos sigue sin
parchear. El sistema heredado solo debe utilizarse como oráculo local de
comportamiento, aislado de redes no confiables.

## Repetir la comprobación

Desde la raíz de este repositorio:

~~~bash
python3 -m unittest discover -s tools/tests -v
python3 tools/audit_sources.py \
  --config config/source-layout.example.json \
  --output reports/source-audit.json
~~~

Un código de salida cero indica que todos los checks obligatorios pasaron. Los
avisos, incluidos los alias provisionales, permanecen visibles en el informe.
