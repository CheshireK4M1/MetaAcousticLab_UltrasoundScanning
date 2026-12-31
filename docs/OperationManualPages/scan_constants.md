# Scan Constants

[← Back to Home](../../Velmax_Scanner_Manual.md#table-of-contents)

## Description

These constants define the scan distance, spacing, point count, motor speed, and timing in [`scanner_control.m`](../../scanner_control.m). The table uses the X axis as an example. The same definitions apply to corresponding variables with a `Y_` or `Z_` prefix.

## Variables and Units

| Variable             | Meaning                                                                                                                                                |  Unit   |
| :------------------- | :----------------------------------------------------------------------------------------------------------------------------------------------------- | :-----: |
| `steps_per_meter`    | Number of motor steps needed to travel one meter.                                                                                                      | steps/m |
| `X_scan_dist`        | Requested scan distance along the X axis.                                                                                                              |    m    |
| `X_step`             | Number of motor steps in one X-axis move.                                                                                                              |  steps  |
| `X_move_resolution`  | Distance per X-axis move, calculated as $\dfrac{X_{\mathrm{step}}}{\mathrm{steps\_per\_meter}}$.                                                       |    m    |
| `X_n`                | Points per row, calculated as $\operatorname{round}\left(\dfrac{X_{\mathrm{scan\_dist}} \times \mathrm{steps\_per\_meter}}{X_{\mathrm{step}}}\right)$. | points  |
| `X_speed`            | Commanded motor speed along the X axis.                                                                                                                | steps/s |
| `time_break_measure` | Pause before every measurement and after each measurement except the first.                                                                            |    s    |
| `time_break_tbd`     | Pause after the first measurement of the scan. It replaces the usual pause after that reading.                                                         |    s    |
| `time_break_reset`   | Intended wait for the scanner to return to the origin. The script currently uses a fixed pause and ignores this variable.                              |    s    |
