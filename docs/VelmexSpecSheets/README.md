# Velmex scanner references

For the VXC-3-CL10 controller and MN10 BiSlides with M02 lead screws. Velmex PDFs downloaded on 2026-12-15. The local filenames describe their contents.

## Converting scan spacing to controller steps

Start with **pages 22–23, Table 3** of the [VXC manual](VXC_5.21_User-Manual_Step-Units-and-Programming.pdf#page=22). With standard 1.8° motors, the VXC uses 400 integer command steps per revolution. The M02 screw advances 2 mm per revolution.

- `2 mm / 400 = 0.005 mm = 5 µm` per integer command step.
- `400 / 0.002 m = 200,000` integer command steps per meter.
- `20 µm / 5 µm = 4` integer command steps per measurement interval.

The two [PC2 X slides](https://velmex.com/product/pc2) move together. The same conversion applies to X, Y and Z. Velmex lists 10 µm typical M02 backlash and 4 µm typical repeatability in the [motorized BiSlide specifications](https://velmex.com/product/bislide-motorized-lead-screw). Check reversal error on the installed scanner before relying on a 20 µm grid.

## Controller and motors

| Local document | Where to look | Velmex source |
| --- | --- | --- |
| [VXC user manual, v5.05–5.21](VXC_5.21_User-Manual_Step-Units-and-Programming.pdf) | pp. 22–23 for step units, p. 121 for VXM-to-VXC command and baud rate changes, p. 123 for microstepping | [PDF](https://velmex.com/wp-content/uploads/2025/03/VXC-Users-Manual-Ver-5_21-Rev-9_1_26.pdf) |
| [VXC-3 quick start](VXC-3_Quick-Start_Connections-and-Setup.pdf) | Connections, motor selection and basic commands | [PDF](https://velmex.com/wp-content/uploads/2018/07/VXC-3-Start-Guide-VXCPLSG-3-4_21_24.pdf) |
| [VXC specification overview](VXC_Controller-Specs-and-Interfaces.pdf) | Commands on pp. 4–5 and controller specifications on p. 11 | [PDF](https://velmex.com/wp-content/uploads/2018/07/VXC-Brochure.pdf) |
| [Motor specifications and wiring](VML232-VML341_Stepper-Motor-Specs-Wiring-and-Torque.pdf) | Connector on p. 1, Z motor VML232-4.0-D on p. 8, X motor VML341-4.0-D on p. 10 | [PDF](https://velmex.com/wp-content/uploads/2018/07/Velmex-Stepper-Motors.pdf) |

The [single-shaft Y motor, VML232-4.0-S](https://velmex.com/product/vml232-4-0-s), links to the same motor PDF. Velmex only lists the double-shaft VML232-4.0-D in that PDF. Its torque graph is for a motor fitted with a damper.

## Stages and mounting

| Local document | Where to look | Velmex source |
| --- | --- | --- |
| [BiSlide catalog](BiSlide_Catalog_Lead-Screws-and-Stage-Specs.pdf) | Motorized M02 lead and travel per step on p. 9 | [PDF](https://velmex.com/wp-content/uploads/2018/07/BiSlide_cat-9-21-15.pdf) |
| [Lead screw torque and load](BiSlide_M02_Lead-Screw-Torque-and-Load.pdf) | M02 curve for lifting and sliding loads | [PDF](https://velmex.com/wp-content/uploads/2018/07/BiSlide-Lead-Screw-Torque.pdf) |
| [BiSlide user guide](BiSlide_User-Guide_Installation-and-Adjustment.pdf) | Stage identification, installation and adjustment | [PDF](https://velmex.com/wp-content/uploads/2018/07/BiSlide-Users-Guide-2021-rev-E.pdf) |
| [BiSlide dimensions](BiSlide_MN10_Dimensional-Drawings.pdf) | Linear stage drawings | [PDF](https://velmex.com/wp-content/uploads/2018/07/BiSlide-Dimensional-Drawings.pdf) |
| [PC2 parallel X assembly](BiSlide_PC2_Parallel-X-Assembly.pdf) | Coupling and alignment of the two X slides | [PDF](https://velmex.com/wp-content/uploads/2018/07/parallel_coupled_assembly_instructions.pdf) |
| [Parallel X dimensions](BiSlide_Parallel-X_Dimensional-Drawings.pdf) | Coupled stage drawings | [PDF](https://velmex.com/wp-content/uploads/2018/07/Parallel-Coupled-BiSlide-Dimensional-Drawings.pdf) |
| [Mounting cleat placement](BiSlide_Mounting-Cleat-Placement.pdf) | MC cleat spacing and positioning | [PDF](https://velmex.com/wp-content/uploads/2018/07/BiSlide-Cleat-Recommendations.pdf) |
