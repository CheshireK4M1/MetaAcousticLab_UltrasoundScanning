# Motor Config

[← Back to Home](../../Velmax_Scanner_Manual.md#table-of-contents)

## Full step vs. integer step vs. microstep

The Velmex system uses a 1.8° stepper motor and an M02 lead screw that advances 2 mm per revolution.

| Parameter | Full step | Integer step (half-step) | Microstep |
| --- | ---: | ---: | ---: |
| Motor rotation | 1.8° | 0.9° | 0.09° |
| Increments per revolution | 200 | 400 | 4,000 |
| Linear displacement | 10 µm | 5 µm | 0.5 µm |
| Increments per meter | 100,000 | 200,000 | 2,000,000 |
| VXC command value | `2` | `1` | `0.1` |
| Increments for 20 µm | 2 | 4 | 40 |
