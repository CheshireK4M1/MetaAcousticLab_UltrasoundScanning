# Scanner Connection and Initialization

[← Back to Home](../../Velmax_Scanner_Manual.md#table-of-contents)

This page contains instructions for checking connection and communication to the Velmax scanner. Three methods including Windows Terminal, macOS terminal and MATLAB command panel are provided.  

[macOS Terminal](#macos-terminal) · [Windows Terminal](#windows-terminal) · [MATLAB Command Window](#matlab-command-window) · [MATLAB connection settings](#matlab-connection-settings) · [Status codes](#status-codes) · [Troubleshooting](#troubleshooting)

## Before connecting

1. Keep clear of the stages. Use the common switched power strip for all three controller supplies. After startup, check for a steady green LED on **each** panel, including the bottom panel with the white Jog buttons. If a panel is dark, stop and check [power and cabling](#troubleshooting).
2. Connect a USB **data** cable to the Micro-B socket labeled **USB** on the bottom panel. Identify the port on the computer you are using. Compare port lists before and after connecting the USB cable if several devices are listed.
3. Close any other program using the port. Do not run [`scanner_control.m`](../../scanner_control.m) for this test. Its original VXM connection uses `COM3` and 9,600 baud, and the script includes motion commands.

The VXC defaults to **57,600 baud, 8 data bits, no parity, 1 stop bit (8N1), and no flow control**. The scripts below wait up to three seconds for a reply. See the [VXC-3 wiring diagram](../VelmexSpecSheets/VXC-3_Quick-Start_Connections-and-Setup.pdf#page=1) and [USB specifications](../VelmexSpecSheets/VXC_5.21_User-Manual_Step-Units-and-Programming.pdf#page=95).

## macOS Terminal

Find the port and check whether an application already has it open. The path below is the one observed on the lab Mac. Substitute your own path throughout if it differs.

```bash
ls /dev/cu.usbmodem*
lsof /dev/cu.usbmodem00047414941
```

If `lsof` lists a process, [release the port](#releasing-a-screen-session) before continuing.

### Python 3

Paste the whole block into Terminal, including the final `PY`. It uses the Python standard library and closes the port automatically.

```bash
python3 - <<'PY'
import fcntl
import os
import select
import termios as t
import time

port = "/dev/cu.usbmodem00047414941"
fd = os.open(port, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
try:
    fcntl.ioctl(fd, t.TIOCEXCL)
    saved = t.tcgetattr(fd)
    attrs = t.tcgetattr(fd)
    attrs[:6] = [0, 0, t.CS8 | t.CREAD | t.CLOCAL, 0, t.B57600, t.B57600]
    attrs[6][t.VMIN] = 1
    attrs[6][t.VTIME] = 0
    t.tcsetattr(fd, t.TCSANOW, attrs)
    try:
        time.sleep(0.25)
        t.tcflush(fd, t.TCIFLUSH)
        os.write(fd, b"V")
        if select.select([fd], [], [], 3)[0]:
            print("Received:", os.read(fd, 1).decode("ascii"))
        else:
            print("No reply within 3 seconds")
    finally:
        t.tcsetattr(fd, t.TCSANOW, saved)
finally:
    os.close(fd)
PY
```

### Interactive screen session

For a manual check, run this command and type **uppercase V once** without pressing Enter. The reply may appear on the same line. Only type the status query. Sending `R` runs the controller's current program.

```bash
screen /dev/cu.usbmodem00047414941 57600
```

#### Releasing a screen session

Press **Ctrl+A**, release both keys, then press **k** and confirm with **y**. Closing Terminal or pressing **Ctrl+A**, **d** can leave `screen` running in the background with the port open.

If already detached, run `screen -ls` and compare the session number with the `screen` PID from `lsof`. To close just that scanner session, replace `12345` below with its actual number. This ends all windows in that session.

```bash
screen -S 12345 -X quit
lsof /dev/cu.usbmodem00047414941
```

Once the port is free, `lsof` should print nothing.

## Windows Terminal

Open **Device Manager → Ports (COM & LPT)** and identify the VXC's COM number. Replace `COM3` in the examples with that port. Choose either method.

### PowerShell

Open a **Windows PowerShell** tab in Windows Terminal. From Command Prompt, enter `powershell.exe -NoProfile` first. Run this command to list the serial ports.

```powershell
[System.IO.Ports.SerialPort]::GetPortNames()
```

Use the built-in [.NET serial port](https://learn.microsoft.com/en-us/dotnet/api/system.io.ports.serialport) to send the query and read a single byte.

```powershell
$port = 'COM3'
$vxc = [System.IO.Ports.SerialPort]::new($port, 57600, 'None', 8, 'One')
try {
    $vxc.Handshake = 'None'
    $vxc.ReadTimeout = 3000
    $vxc.WriteTimeout = 3000
    $vxc.Open()
    $vxc.DiscardInBuffer()
    $vxc.Write('V')
    $reply = [char]$vxc.ReadByte()
    "Received: $reply"
} catch [System.TimeoutException] {
    "Serial operation timed out after 3 seconds"
} finally {
    $vxc.Dispose()
}
```

### Python in Command Prompt or PowerShell

If you use Python 3 with the Windows `py` launcher, install [pySerial](https://pyserial.readthedocs.io/en/latest/shortintro.html) once and list the ports.

```bat
py -m pip install pyserial
py -m serial.tools.list_ports -v
```

Save this code as `check_vxc.py`, update the port, then run `py check_vxc.py` from its folder. The `with` block closes the port automatically.

```python
import serial

with serial.Serial("COM3", 57600, timeout=3, write_timeout=3) as vxc:
    vxc.reset_input_buffer()
    vxc.write(b"V")
    reply = vxc.read(1)
    if reply:
        print("Received:", reply.decode("ascii"))
    else:
        print("No reply within 3 seconds")
```

## MATLAB Command Window

Run these lines in MATLAB on either platform. The transpose displays one port per row. [`serialportlist("all")`](https://www.mathworks.com/help/matlab/ref/serialportlist.html) includes busy ports. The second list shows which ones MATLAB can open.

```matlab
disp(serialportlist("all").')
disp(serialportlist("available").')
```

Select the VXC port from the available list. On Windows, replace the first line with `port = "COM3";` using the correct COM number.

```matlab
port = "/dev/cu.usbmodem00047414941";
vxc = serialport(port, 57600, "Timeout", 3);
```

### MATLAB connection settings

With `vxc` open, enter any expression below in the Command Window to display its value. These properties show MATLAB's current serial settings. Reading them sends no command to the controller.

| MATLAB expression | What it shows | Expected value for this test |
| --- | --- | --- |
| `vxc.BaudRate` | Serial communication rate in baud | `57600` |
| `vxc.DataBits` | Number of data bits per frame | `8` |
| `vxc.Parity` | Parity mode for error detection | `"none"` |
| `vxc.StopBits` | Number of stop bits per frame | `1` |
| `vxc.FlowControl` | Method used to pause and resume transmission | `"none"` |
| `vxc.Timeout` | Maximum time MATLAB waits for a read, in seconds | `3` |

### Test communication

Run this block with the same `vxc` connection to request the controller's status and release the port.

```matlab
try
    flush(vxc);
    command = 'V';
    command_byte = uint8(command);
    write(vxc, command_byte, "uint8");
    raw_response = read(vxc, 1, "uint8");
    if isempty(raw_response)
        disp("No reply within 3 seconds")
    else
        response = char(raw_response)
    end
catch err
    clear vxc
    rethrow(err)
end
clear vxc
```

[`serialport`](https://www.mathworks.com/help/matlab/ref/serialport.html) opens the connection. `flush` clears buffered data on the computer. `write` sends ASCII `V` (86) without a newline. `read` waits for one byte, and `char` converts a reply such as 74 to `'J'`. Use `clear vxc` to release the port if you interrupt the test.

## Status codes

Any of these replies confirms two-way communication. Check the controller state separately before attempting motion. The codes are case-sensitive. See [Verify Status, page 60](../VelmexSpecSheets/VXC_5.21_User-Manual_Step-Units-and-Programming.pdf#page=60).

| Reply | Controller state |
| --- | --- |
| `J` | Local Jog mode, stationary. Expected after normal startup. |
| `R` | Online and ready. |
| `B` | Online and busy running a program. |
| `b` | Local Jog mode, motor moving. |
| `F` | Controller fault. Resolve the fault before continuing. |

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| A panel is dark | USB can power the serial interface even with the bottom module off. Follow the lab shutdown procedure and switch all three supplies off together before checking external power connections. Leave the system off if the fault persists. See [VXC power checks, page 90](../VelmexSpecSheets/VXC_5.21_User-Manual_Step-Units-and-Programming.pdf#page=90). |
| No USB port appears | Check the USB data cable, adapter and front-panel USB socket. Repeat port discovery. |
| MATLAB shows the port only under `"all"`, or Windows reports access denied | Close the application using the port. Check for a [detached screen session](#releasing-a-screen-session) on macOS or run `clear vxc` for an existing MATLAB connection. |
| Timeout or unreadable reply | Confirm all three panels have power, verify the selected port and check the configured baud rate. See [VXC baud settings, page 119](../VelmexSpecSheets/VXC_5.21_User-Manual_Step-Units-and-Programming.pdf#page=119). |
