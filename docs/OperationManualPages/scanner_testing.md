# Scanner Motion Testing

[← Back to Home](../../Velmax_Scanner_Manual.md#table-of-contents)

This page includes information related to motion testing of the scanner stage. Use [`scanner_test.m`](../../tests/scanner_test.m) in the `tests` folder to measure the travel between the negative and positive limit switches on each axis, as well as testing movement behavior of the motors. The test runs **X → Y → Z** without collecting ultrasound data.

[Test modes](#test-modes) · [Expected results](#expected-results) · [Storage and saving rules](#storage-and-saving-rules)

## Test modes

Open the project's `tests` folder in MATLAB and [check the USB connection](scanner_connection.md#matlab-command-window). Close any existing connection to the scanner port before starting the test.

**Before motion**, check all six switches, clear people and cables from the full travel path, and secure the vertical load. Stay at the physical Stop button and emergency cutoff throughout the run.

| MATLAB Command Window | Motion | Purpose |
| --- | --- | --- |
| `scanner_test` | None | Preview the sequence and speeds without opening the USB port |
| `scanner_test("check")` | None | Check the VXC configuration and report positions and switch states |
| `scanner_test("run")` | X, Y, Z | Measure all three spans and park each axis |
| `scanner_test("calibrate")` | X, Y, Z | Remeasure all three spans after moving a switch, ignoring previous measurements |
| `scanner_test("releaseX")` | X only | Release X− from verified zero with X− active and update only `X_park_mm` in the workspace |

The default and recommended maximum travel speed is **5 mm/s**. Homing and switch approaches use 4 mm/s. The script warns above 5 mm/s and blocks speeds above 10 mm/s. **10 mm/s is generally not recommended.**

## Expected results

Each axis sets zero at its negative switch and travels once to its positive switch. The Command Window reports each span in steps and millimeters, using [200 VXC integer steps per millimeter](motor_config.md), then prints the parking position.

- **X** returns to X− and moves forward in 0.05 mm increments until the switch releases, up to 2 mm. Zero stays at X−.
- **Y and Z** each park at the midpoint of their newly measured span.

After verifying all three positions, confirming all six switches are inactive and returning the VXC to Jog mode, MATLAB puts five variables in the **base workspace**.

| Variable | Meaning | Unit or type |
| --- | --- | --- |
| `X_span_mm` | Travel from X− to X+ | mm |
| `Y_span_mm` | Travel from Y− to Y+ | mm |
| `Z_span_mm` | Travel from Z− to Z+ | mm |
| `X_park_mm` | Positive offset from X− after the switch releases | mm |
| `scanner_spans` | Summary of the three spans and final positions | 3 × 3 table |

MATLAB displays `scanner_spans` at the end of the test. Enter `disp(scanner_spans)` to see it again. The example below shows a 5 mm/s run. Actual spans depend on switch placement.

| Axis | `Span_steps` | `Span_mm` | `Final_mm` |
| --- | ---: | ---: | ---: |
| X | 122,299 | 611.495 | 0.2500 |
| Y | 122,061 | 610.305 | 305.1525 |
| Z | 126,908 | 634.540 | 317.2700 |

## Storage and saving rules

MATLAB keeps **one results file**, `scanner_spans.mat`, in the `tests` folder beside `scanner_test.m`. It contains the same five variables as the workspace and stays in place between runs.

| Test outcome | What happens to `scanner_spans.mat` |
| --- | --- |
| First successful `run` or `calibrate` | MATLAB creates the file |
| Later successful `run` or `calibrate` | MATLAB writes and verifies a temporary file, then replaces the previous results. Copy the file before the next test if you need a history |
| Motion stops early or a final position, switch or Jog check fails | The previous file stays unchanged. The workspace may still show results from an earlier test |
| Preview, `check` or `releaseX` | The saved file stays unchanged |

**Confirm the save** by looking for `Saved scanner results to` followed by the full path in the Command Window. MATLAB updates the workspace before writing the file, so the table can appear even if saving fails.

On the next `run`, MATLAB uses the saved spans to slow down 15 mm before each expected positive switch. It measures every span again. With no saved file, or in `calibrate` mode, the entire positive search runs at 4 mm/s. Use `calibrate` after moving a switch.

To reload the last saved results without moving the scanner, open the project's `tests` folder in MATLAB and enter `load("scanner_spans.mat")`.
