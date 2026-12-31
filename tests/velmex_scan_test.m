function S = velmex_scan_test(mode, port, opts)
%VELMEX_SCAN_TEST Test VXC motion and PicoScope acquisition on a short X scan.
%   S = velmex_scan_test                  Simulate both devices, no USB needed.
%   S = velmex_scan_test("check")         Read XYZ and capture here, no motion.
%   S = velmex_scan_test("run")           Supervised scan from the current X.
%   S = velmex_scan_test("run","COM7")    Override the VXC serial port.
%
% Run on the computer connected to BOTH devices. Confirm the VXC port with
% serialportlist("available"). The Windows example default is COM3. Close
% other connections to the port, the hydrophone GUI and the PicoScope app.
% Requires Instrument Control Toolbox, PicoSDK, PicoScope Support Toolbox,
% PS5000aConfig.m and picotech_ps5000a_generic.mdd on the MATLAB path.
% The PicoScope 5000A driver opens the first available scope by USB.
%
% Use the xyz_hydrophone_gui_v6 defaults. CH A hydrophone +/-2 V, CH B
% sync +/-5 V, one rising 1.5 V edge per burst, three 200 us shots at
% 12 bits and 0 dB gain correction. The transmitter operates independently.
% This function cannot start or stop it.
%
% Read docs/scanner_testing.md before motion. Start clear of all switches.
% Verify clearance from here to X +1 mm and back. Supervise at physical
% Stop and the emergency cutoff. The register cannot detect missed steps.
% No homing, zeroing, Y/Z moves, or automatic recovery move on error.
%
% S.voltage_V(:,shot,point) corresponds to S.time_s and S.position_mm(point,:).
% S.triggerPrefix_V stores the first 3 us of CH B. S.capturedAt(point,shot)
% is the host completion time. S.vpp_mV is the mean of the shot amplitudes.
% The measurements are scope voltages with no pressure calibration.
% Successful tests replace only their mode's file in hydrophone_data.
% Use OutputDir="..." or ShowPlot=false to change the output settings.

arguments
    mode (1,1) string {mustBeMember(mode,["simulate","check","run"])} = "simulate"
    port (1,1) string = defaultPort()
    opts.OutputDir (1,1) string = fullfile(pwd,"hydrophone_data")
    opts.ShowPlot (1,1) logical = usejava('desktop')
end

stepsPerMM = 200;                     % VXC integer steps, M02 lead screw
speed = 200;                          % 1 mm/s
settle_s = 0.5;
offset = [0 50 100 150 200 150 100 50 0]';  % steps from current X
if mode == "check", offset = 0; end
sim = mode == "simulate";
n = numel(offset);
S.mode = mode;
S.xOffset_mm = offset / stepsPerMM;
S.speed_mm_s = speed / stepsPerMM;
S.settle_s = settle_s;
S.position_mm = nan(n,3);
S.vpp_mV = nan(n,1);
S.peak_MHz = nan(n,1);
S.shotsPerPosition = 3;
S.capture_us = 200;
S.bits = 12;
S.triggerLevel_V = 1.5;
S.capturedAt = NaT(n,S.shotsPerPosition);
S.file = fullfile(opts.OutputDir,"velmex_scan_" + mode + ".mat");
if ~isfolder(opts.OutputDir)
    [ok,why] = mkdir(opts.OutputDir);
    assert(ok,'Cannot create output folder. %s',why);
end
% Check that we can stage results before connecting to either instrument.
assert(~isfolder(S.file),'Expected a MAT file at %s.',S.file);
pending = [tempname(opts.OutputDir) '.mat'];
fileGuard = onCleanup(@() discardPending(pending));
save(pending,'S','-v7');

if sim
    fprintf('SIMULATION - no device connections or settling delays.\n');
    S.scope = "Synthetic 4 MHz burst";
    start = [0 0 0];
    pos = start;
    scope.dt = 20e-9;
    scope.n = round(S.capture_us*1e-6/scope.dt);
else
    % Keep both connections open for the entire scan.
    assert(~isempty(which('icdevice')) && ~isempty(which('PS5000aConfig')), ...
        'Install the PicoScope MATLAB driver and Instrument Control Toolbox first.');
    enums = picoEnums();
    device = icdevice('picotech_ps5000a_generic','');
    scopeGuard = onCleanup(@() closePico(device));
    scope = setupPico(device,enums,S);
    S.scope = "PicoScope 5000A";
    fprintf('PicoScope connected at %.1f MS/s. Opening VXC on %s.\n',1e-6/scope.dt,port);
    vxc = serialport(port,57600,"Timeout",3);
    vxc.UserData = "offline";
    stageGuard = onCleanup(@() releaseStage(vxc));
    configureTerminator(vxc,"CR");
    flush(vxc);
    expectStatus(vxc,'J');
    vxc.UserData = "online";
    send(vxc,'F');
    expectStatus(vxc,'R');
    checkConfiguration(vxc);
    start = readStage(vxc);
    S.port = port;
    fprintf('Starting XYZ registers (mm)  %.4f  %.4f  %.4f\n',start/stepsPerMM);
end

S.time_s = (0:scope.n-1)'*scope.dt;
prefix = min(scope.n,ceil(3e-6/scope.dt));
S.voltage_V = nan(scope.n,S.shotsPerPosition,n);
S.triggerPrefix_V = nan(prefix,S.shotsPerPosition,n);

% Require all three starting shots before issuing any motion command.
fprintf('Point  X offset (mm)   Vpp (mV)   FFT peak (MHz)\n');
for k = 1:n
    if k > 1
        delta = offset(k) - offset(k-1);
        if sim
            pos(1) = pos(1) + delta;
        else
            if k == 2
                fprintf(['Verify all 6 switches, load support and cable clearance.\n' ...
                    'X moves +1 mm and back in 0.25 mm steps at 1 mm/s. Stay at Stop and cutoff.\n']);
                assert(strcmp(input('Type SCAN to move, or press Enter to cancel: ','s'),'SCAN'), ...
                    'Scan cancelled before motion.');
            end
            verifyStage(vxc,start + [offset(k-1) 0 0]);
            moveX(vxc,delta,speed);
        end
    end
    target = start + [offset(k) 0 0];
    if sim
        assert(isequal(pos,target),'Simulated position mismatch.');
    else
        pos = verifyStage(vxc,target);
        pause(settle_s);
    end
    for shot = 1:S.shotsPerPosition
        if sim
            [v,b] = syntheticBurst(S.time_s,pos(1)/stepsPerMM,shot);
        else
            [v,b] = capturePico(scope);
        end
        S.capturedAt(k,shot) = datetime('now');
        assert(all(isfinite(v)) && max(v)>min(v) && all(isfinite(b)), ...
            'Invalid or flat trace at point %d, shot %d. Check the signal.',k,shot);
        S.voltage_V(:,shot,k) = v;
        S.triggerPrefix_V(:,shot,k) = b(1:prefix);
    end
    if ~sim, verifyStage(vxc,target); end
    S.position_mm(k,:) = pos/stepsPerMM;
    V = S.voltage_V(:,:,k);
    S.vpp_mV(k) = 1e3*mean(max(V,[],1)-min(V,[],1));
    spectrum = mean(abs(fft(V-mean(V,1),[],1)),2);
    [~,bin] = max(spectrum(2:floor(scope.n/2)+1));
    S.peak_MHz(k) = bin/(scope.n*scope.dt)/1e6;
    fprintf('%3d %11.3f %14.3f %13.4f\n',k,S.xOffset_mm(k),S.vpp_mV(k),S.peak_MHz(k));
end
assert(isequal(pos,start),'Final position differs from the start.');
if ~sim
    restoreJog(vxc);
    clear stageGuard scopeGuard
end

% Commit only a complete test. Keep calibration and other modes separate.
save(pending,'S','-v7');
saved = load(pending,'S');
assert(isequal(saved.S,S) && ~isfolder(S.file),'Cannot verify the scan file.');
movefile(pending,S.file);
fprintf('Saved scan data to %s\n',S.file);
if opts.ShowPlot
    plotScan(S);
end
end

function port = defaultPort()
if ispc
    port = "COM3";
elseif ismac
    port = "/dev/cu.usbmodem00047414941";
else
    port = "/dev/ttyACM0";
end
end

function [v,b] = syntheticBurst(t,x,shot)
% A 20-cycle burst with a Gaussian profile and repeatable shot variation.
tau = t-50e-6;
amplitude = 0.25*exp(-0.5*((x-0.5)/0.25)^2) * (1+0.02*(shot-2));
v = amplitude * sin(2*pi*4e6*tau) .* (abs(tau)<2.5e-6);
b = 3.3*double(t<1e-6);
end

function plotScan(S)
figure('Name',char("Velmex scan - " + S.mode),'NumberTitle','off');
tiledlayout(2,1);
nexttile
[~,k] = max(S.vpp_mV);
plot(S.time_s*1e6,S.voltage_V(:,:,k)*1e3);
xlabel('Time (us)'); ylabel('Signal (mV)'); grid on
title(sprintf('%s | point %d at X offset %.2f mm',S.mode,k,S.xOffset_mm(k)));
nexttile
[~,turn] = max(S.xOffset_mm);
plot(S.xOffset_mm(1:turn),S.vpp_mV(1:turn),'-o');
if turn > 1
    hold on
    plot(S.xOffset_mm(turn:end),S.vpp_mV(turn:end),'--x');
    legend('Outward','Return');
end
xlabel('X offset from start (mm)'); ylabel('Peak-to-peak (mV)'); grid on
end

function discardPending(path)
if isfile(path), delete(path); end
end

%% Velmex VXC. Match scanner_test.m without invoking its homing sequence.
function checkConfiguration(vxc)
% Reject unexpected setup, disabled Stop, or a preloaded/associated program.
expect(vxc,'getDM,','1');
expect(vxc,'getI,','7');
expect(vxc,'PM,','0');
expect(vxc,'PMA,','0');
expect(vxc,'Mem,','256');
motorTypes = 'FEE';
for m = 1:3
    expect(vxc,sprintf('getMT%dM=,',m),motorTypes(m));
    expect(vxc,sprintf('getL%dM,',m),'1');
    expect(vxc,sprintf('getHS%dM,',m),'0');
    expect(vxc,sprintf('getK%dM,',m),'0');
end
end

function pos = verifyStage(vxc,target)
pos = readStage(vxc);
% Allow only floating-point roundoff when adding to a fractional register.
assert(all(abs(pos-target)<1e-8),'Expected XYZ steps %s, read %s. Motion aborted.', ...
    mat2str(target),mat2str(pos));
end

function pos = readStage(vxc)
expectStatus(vxc,'R');
axes = 'XYZ';
pos = zeros(1,3);
for m = 1:3
    send(vxc,sprintf('get?%dM,',m));
    bits = readByte(vxc);
    assert(bits <= 7 && bitand(bits,3) == 0, ...
        'Active limit or invalid %c switch byte (%d). Check the stage.',axes(m),bits);
    send(vxc,axes(m));
    reply = readLineChecked(vxc);
    assert(~isempty(regexp(reply,'^[+-]?\d+(\.\d)?$','once')), ...
        'Bad %c register value "%s".',axes(m),reply);
    pos(m) = str2double(reply);
end
end

function moveX(vxc,delta,speed)
assert(abs(delta) == 50 && speed == 200,'Unexpected test increment or speed.');
expectStatus(vxc,'R');
vxc.UserData = "moving";
send(vxc,sprintf('C,S1M%d,I1M%d,R',speed,delta));
timer = tic;
while vxc.NumBytesAvailable == 0
    assert(toc(timer) < abs(delta)/speed+5,'VXC motion timed out. Check physical Stop.');
    pause(0.02);
end
assert(readByte(vxc) == double('^'),'VXC did not confirm index completion.');
send(vxc,'C');                       % Clear the completed program before Jog
expectStatus(vxc,'R');
vxc.UserData = "online";
end

function expect(vxc,query,wanted)
send(vxc,query);
reply = readLineChecked(vxc);
assert(strcmp(reply,wanted),'VXC %s returned "%s", expected "%s".',query,reply,wanted);
end

function expectStatus(vxc,expected)
send(vxc,'V');
status = char(readByte(vxc));
assert(status == expected,'VXC status %c, expected %c. Check the controller.',status,expected);
end

function send(vxc,cmd)
write(vxc,uint8(cmd),"uint8");
end

function b = readByte(vxc)
b = read(vxc,1,"uint8");
assert(~isempty(b),'VXC reply timed out.');
end

function reply = readLineChecked(connection)
line = readline(connection);
assert(~isempty(line) && strlength(strtrim(line)) > 0,'Empty or timed-out instrument reply.');
reply = char(strtrim(line));
end

function restoreJog(vxc)
send(vxc,'Q');
expectStatus(vxc,'J');
vxc.UserData = "offline";
end

function releaseStage(vxc)
% Also runs on Ctrl+C. Never initiate a return move during cleanup.
try
    if vxc.UserData == "moving"
        send(vxc,'K');
        assert(readByte(vxc) == double('^'),'No stop acknowledgement.');
        send(vxc,'C');
    end
    if vxc.UserData ~= "offline", restoreJog(vxc); end
catch err
    warning('velmex_scan_test:stop','Check physical Stop and controller. %s',err.message);
end
delete(vxc);
end

%% PicoScope 5000A block acquisition, following xyz_hydrophone_gui_v6.m
function E = picoEnums()
ps5000aEnuminfo = [];
PS5000aConfig;
E = ps5000aEnuminfo;
end

function scope = setupPico(d,E,cfg)
connect(d);
set(d,'displayOutput',0);
A = E.enPS5000AChannel.PS5000A_CHANNEL_A;
B = E.enPS5000AChannel.PS5000A_CHANNEL_B;
dc = E.enPS5000ACoupling.PS5000A_DC;
range = E.enPS5000ARange;
picoOK(invoke(d,'ps5000aSetChannel',A,PicoConstants.TRUE,dc,range.PS5000A_2V,0));
picoOK(invoke(d,'ps5000aSetChannel',B,PicoConstants.TRUE,dc,range.PS5000A_5V,0));
if d.channelCount == PicoConstants.QUAD_SCOPE
    for channel = 2:3
        picoOK(invoke(d,'ps5000aSetChannel',channel,PicoConstants.FALSE,dc,range.PS5000A_5V,0));
    end
end
[status,~] = invoke(d,'ps5000aSetDeviceResolution',cfg.bits);
picoOK(status);
set(d,'numPreTriggerSamples',0);
set(d,'numPostTriggerSamples',1000);
for tb = 1:100
    [status,ns,capacity] = invoke(d,'ps5000aGetTimebase2',tb,0);
    if status ~= PicoStatus.PICO_INVALID_TIMEBASE, break; end
end
picoOK(status);
scope.dt = double(ns)*1e-9;
scope.n = round(cfg.capture_us*1e-6/scope.dt);
assert(scope.n>=3 && scope.n<=capacity,'Unsupported PicoScope capture length.');
set(d,'timebase',tb);
set(d,'numPostTriggerSamples',scope.n);
trigger = get(d,'Trigger');
set(trigger(1),'autoTriggerMs',0);
picoOK(invoke(trigger(1),'setSimpleTrigger',B,cfg.triggerLevel_V*1000,E.enPS5000AThresholdDirection.PS5000A_RISING));
block = get(d,'Block');
scope.block = block(1);
scope.ratio = E.enPS5000ARatioMode.PS5000A_RATIO_MODE_NONE;
scope.device = d;
end

function [v,b] = capturePico(scope)
picoOK(invoke(scope.block,'ps5000aRunBlock',0));
timer = tic;
while true
    [status,ready] = invoke(scope.block,'ps5000aIsReady');
    picoOK(status);
    if ready, break; end
    assert(toc(timer)<5,'PicoScope timeout. Check CH B sync and 1.5 V rising trigger.');
    pause(0.005);
end
[count,overflow,a,b] = invoke(scope.block,'getBlockData',0,0,1,scope.ratio);
picoOK(invoke(scope.device,'ps5000aStop'));
assert(count==scope.n && count==numel(a) && count==numel(b),'Incomplete PicoScope block.');
assert(bitand(double(overflow),3)==0,'PicoScope overflow. Check CH A/B input ranges.');
v = double(a(:))/1000;                % Driver returns millivolts
b = double(b(:))/1000;
end

function picoOK(status)
assert(status == PicoStatus.PICO_OK,'PicoScope driver returned status %d.',status);
end

function closePico(d)
try
    invoke(d,'ps5000aStop');
catch err
    warning('velmex_scan_test:picoStop','%s',err.message);
end
try
    disconnect(d);
catch err
    warning('velmex_scan_test:picoDisconnect','%s',err.message);
end
delete(d);
end
