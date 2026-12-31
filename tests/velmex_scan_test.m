function S = velmex_scan_test(mode, port, opts)
%VELMEX_SCAN_TEST Center XYZ, then acquire a 5 mm by 5 mm XY raster.
%   S = velmex_scan_test                     Simulate, no hardware or waits.
%   S = velmex_scan_test("check","COM4")     Read XYZ and capture here. No motion.
%   S = velmex_scan_test("run","COM4")       Supervised scan after confirmation.
%
% For run, use scanner_test("calibrate",port) first to measure travel and
% establish zero at each negative switch. That separate operation moves all
% axes over their FULL travel. See docs/OperationManualPages/scanner_testing.md.
% Recalibrate after a power cycle, lost position, re-zero or switch change.
% A saved span alone cannot establish where the stage is.
%
% The VXC starts in idle Jog. Verify limits, cable clearance and load support
% for the entire path. Stay at the physical Stop and emergency cutoff.
% Only a successful scan returns to center. There is no homing or recovery
% move in this function. Registers cannot detect mechanical slip.
%
% PicoScope 5000A, CH A only, DC coupled at +/-2 V. Each capture starts
% immediately when armed. No trigger or transmitter sync is required.
% For pulsed signals, a 200 us capture may miss the burst.
% Requires PicoSDK and the Pico MATLAB driver's platform prototype and thunk.
% The default Windows installation is detected automatically.
%
% Each run creates a unique v7.3 MAT file under OutputDir (hydrophone_data).
% M = matfile(S.file); V = M.voltage_V(:,:,k);  % CH A samples x shots, point k
% Only CH A waveforms are saved. M.pointLog stores one row
% per completed point [index, XYZ register mm, Vpp mV, peak MHz, shot UTC
% times in POSIX seconds]. Each full scan row is saved before moving on.
% M.S includes the planned path and final summary.
% Options: OutputDir="...", ShowPlot=false.

arguments
    mode (1,1) string {mustBeMember(mode,["simulate","check","run"])} = "simulate"
    port (1,1) string = defaultPort()
    opts.OutputDir (1,1) string = fullfile(pwd,"hydrophone_data")
    opts.ShowPlot (1,1) logical = usejava('desktop')
end

stepsPerMM = 200;                         % M02, integer VXC command units
S.mode = mode;
S.port = port;
S.halfWidth_mm = 2.5;
S.step_mm = 0.25;
S.speed_mm_s = 5;
S.settle_s = 1;
S.shotsPerPosition = 3;
S.capture_us = 200;
S.bits = 12;
S.dataChannel = "A";
S.triggerEnabled = false;
speed = S.speed_mm_s * stepsPerMM;
sim = mode == "simulate";
scanning = mode ~= "check";
offset = rasterSteps(S.halfWidth_mm, S.step_mm, stepsPerMM);
span = [];
if sim
    % Odd spans exercise half-step centers without using lab calibration.
    span = [120001 119999 120000];
    start = [50 58000 62000];
    scope.dt = 20e-9;
    scope.n = round(S.capture_us*1e-6/scope.dt);
    S.scope = "Simulated 4 MHz burst";
    fprintf('SIMULATION only. No instruments, motion or waits.\n');
else
    assert(strcmp(pause('query'),'on'),'Enable MATLAB pauses before testing.');
    if scanning
        span = calibratedSpans(stepsPerMM);
    else
        offset = [0 0 0];
    end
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
    fprintf('VXC on %s ready. All limit switches inactive.\n',port);
end

if scanning
    center = span / 2;
    targets = center + offset;
    assert(all(start > 0 & start < span), ...
        'XYZ outside calibrated interior. Check registers and recalibrate.');
    assert(all(targets > 0 & targets < span,'all'), ...
        'The full scan must fit strictly inside the measured travel.');
else
    center = [];
    targets = start;
end
n = size(targets,1);
S.span_mm = span / stepsPerMM;
S.center_mm = center / stepsPerMM;
S.start_mm = start / stepsPerMM;
S.xOffset_mm = offset(:,1) / stepsPerMM;
S.yOffset_mm = offset(:,2) / stepsPerMM;
S.target_mm = targets / stepsPerMM;
S.position_mm = nan(n,3);
S.vpp_mV = nan(n,1);
S.peak_MHz = nan(n,1);
S.capturedAt = NaT(n,S.shotsPerPosition,'TimeZone','UTC');
fprintf('Start XYZ (mm)   %.4f   %.4f   %.4f\n', S.start_mm);
if ~sim
    [scope,scopeGuard] = openPico(S); %#ok<ASGLU> Keep the scope open until cleanup.
    S.scope = "PicoScope " + scope.model;
end
S.time_s = (0:scope.n-1)' * scope.dt;
S.complete = false;
fprintf('CH A only, untriggered. %d captures of %g us per point at %.1f MS/s.\n', ...
    S.shotsPerPosition,S.capture_us,1e-6/scope.dt);
if scanning
    fprintf('Center XYZ (mm)  %.4f   %.4f   %.4f\n', S.center_mm);
    fprintf(['Center X, Y, Z in order, then go to (-%g,-%g) mm from center.\n' ...
        '%d points, %g mm spacing, %g mm/s, %g s per stop plus acquisition.\n' ...
        'Z stays centered. Return XY to center only on success.\n'], ...
        S.halfWidth_mm,S.halfWidth_mm,n,S.step_mm,S.speed_mm_s,S.settle_s);
end

% Check storage before any move. Buffer one row to limit disk overhead.
bytes = 4 * scope.n * S.shotsPerPosition * n;
[ok,why] = mkdir(opts.OutputDir);
assert(ok,'Cannot create output folder. %s',why);
if usejava('jvm')
    folder = java.io.File(char(opts.OutputDir));
    assert(double(folder.getUsableSpace()) > 1.1*bytes, ...
        'Insufficient space for %.2f GB of traces plus overhead.',bytes/1e9);
end
stamp = string(datetime('now','Format','yyyyMMdd_HHmmss_SSS'));
S.file = fullfile(opts.OutputDir,"velmex_scan_" + mode + "_" + stamp + ".mat");
assert(~isfile(S.file),'Output file already exists.');
fprintf('Output (%.2f GB before compression)  %s\n',bytes/1e9,S.file);
if mode == "run"
    fprintf(['Confirm current XYZ zeros at negative switches since power-up, all six\n' ...
        'switches working, clear path and secured load. Stay at Stop and cutoff.\n']);
    assert(strcmp(input('Type SCAN to center and scan, or Enter to cancel: ','s'),'SCAN'), ...
        'Cancelled before motion.');
end
data = matfile(S.file,'Writable',true);
data.S = S;
rowLength = numel(unique(offset(:,1)));
rowV = zeros(scope.n,S.shotsPerPosition,rowLength,'single');
if scanning
    data.voltage_V(scope.n,S.shotsPerPosition,n) = single(0);
end
data.pointLog = nan(n,6+S.shotsPerPosition);

pos = start;
if sim
    vxc = [];
end
if scanning
    pos = positionStage(vxc,pos,center,speed,span);
    fprintf('XYZ center verified. Moving to first grid point.\n');
    pos = positionStage(vxc,pos,targets(1,:),speed,span);
end

for k = 1:n
    target = targets(k,:);
    if k > 1
        % Includes row changes. Only one XY axis moves by one step.
        delta = target - targets(k-1,:);
        assert(delta(3)==0 && nnz(delta)==1 && sum(abs(delta))==S.step_mm*stepsPerMM, ...
            'Invalid raster move at point %d.',k);
        pos = positionStage(vxc,pos,target,speed,span);
    end
    if sim
        actual = pos;
    else
        pause(S.settle_s);
        actual = verifyStage(vxc,target);
    end
    V = zeros(scope.n,S.shotsPerPosition,'single');
    for shot = 1:S.shotsPerPosition
        if sim
            v = syntheticBurst(S.time_s,offset(k,1:2)/stepsPerMM,shot);
        else
            v = capturePico(scope);
        end
        S.capturedAt(k,shot) = datetime('now','TimeZone','UTC');
        assert(all(isfinite(v)) && max(v)>min(v), ...
            'Invalid or flat trace at point %d, shot %d.',k,shot);
        V(:,shot) = v;
    end
    if ~sim
        verifyStage(vxc,target);
    end
    S.position_mm(k,:) = actual / stepsPerMM;
    S.vpp_mV(k) = 1e3*mean(max(V,[],1)-min(V,[],1));
    spectrum = mean(abs(fft(V-mean(V,1),[],1)),2);
    [~,bin] = max(spectrum(2:floor(scope.n/2)+1));
    S.peak_MHz(k) = bin/(scope.n*scope.dt)/1e6;
    col = mod(k-1,rowLength)+1;
    rowV(:,:,col) = V;
    if col==rowLength
        points = (k-rowLength+1):k;
        if scanning
            data.voltage_V(:,:,points) = rowV;
        else
            data.voltage_V = rowV;
        end
        % Log last. NaNs identify rows not fully written if interrupted.
        data.pointLog(points,:) = [points.' S.position_mm(points,:) ...
            S.vpp_mV(points) S.peak_MHz(points) posixtime(S.capturedAt(points,:))];
    end
    if col==rowLength || k==1
        fprintf('%4d/%d  XY offset (%6.2f,%6.2f) mm   %.2f mVpp   %.3f MHz\n', ...
            k,n,S.xOffset_mm(k),S.yOffset_mm(k),S.vpp_mV(k),S.peak_MHz(k));
    end
end

if scanning
    pos = positionStage(vxc,pos,center,speed,span);
end
if ~sim
    pos = verifyStage(vxc,pos);
    restoreJog(vxc);
    clear stageGuard scopeGuard
end
S.final_mm = pos/stepsPerMM;
S.complete = true;
data.S = S;
fprintf('Completed %d points. Saved %s\n',n,S.file);
if opts.ShowPlot && scanning
    [x,~,ix] = unique(S.xOffset_mm);
    [y,~,iy] = unique(S.yOffset_mm);
    figure('Name',char("Velmex XY - " + mode),'NumberTitle','off');
    imagesc(x,y,accumarray([iy ix],S.vpp_mV));
    axis xy equal tight
    xlabel('X from center (mm)'); ylabel('Y from center (mm)');
    title('Mean peak-to-peak voltage (mV)'); colorbar
end
end

function port = defaultPort()
if ispc
    port = "COM4";
elseif ismac
    port = "/dev/cu.usbmodem00047414941";
else
    port = "/dev/ttyACM0";
end
end

function offset = rasterSteps(radius,spacing,stepsPerMM)
r = radius * stepsPerMM;
step = spacing * stepsPerMM;
assert(step>0 && step==fix(step) && r>0 && mod(r,step)==0,'Invalid grid.');
grid = -r:step:r;
[x,y] = meshgrid(grid,grid);
x(2:2:end,:) = fliplr(x(2:2:end,:));
offset = [reshape(x.',[],1) reshape(y.',[],1) zeros(numel(x),1)];
end

function span = calibratedSpans(stepsPerMM)
file = fullfile(fileparts(mfilename('fullpath')),'scanner_spans.mat');
assert(isfile(file),['Missing %s. First perform a supervised full-travel calibration ' ...
    'with scanner_test("calibrate",port).'],file);
cal = load(file,'X_span_mm','Y_span_mm','Z_span_mm');
mm = [cal.X_span_mm cal.Y_span_mm cal.Z_span_mm];
validateattributes(mm,{'double'},{'size',[1 3],'real','finite','positive'});
span = round(mm * stepsPerMM);
assert(all(abs(span - mm*stepsPerMM)<1e-7) && all(span <= [762 762 635]*stepsPerMM), ...
    'Invalid measured spans. Recalibrate before scanning.');
end

function v = syntheticBurst(t,xy,shot)
tau = t-50e-6;
amplitude = 0.25*exp(-sum(xy.^2)/(2*2^2)) * (1+0.02*(shot-2));
v = amplitude * sin(2*pi*4e6*tau) .* (abs(tau)<2.5e-6);
end

%% Velmex VXC
function current = positionStage(vxc,current,target,speed,span)
% Use absolute indexes. Retain commanded half steps between moves even
% when the controller reports only whole steps in its XYZ registers.
assert(all(target > 0 & target < span) && speed>0 && speed<=1000, ...
    'Target outside measured travel or invalid speed.');
for axis = 1:3
    distance = abs(target(axis) - current(axis));
    if distance == 0, continue; end
    next = current;
    next(axis) = target(axis);
    if ~isempty(vxc)
        verifyStage(vxc,current);
        vxc.UserData = "moving";
        send(vxc,sprintf('C,S%dM%d,IA%dM%.1f,R',axis,speed,axis,target(axis)));
        timer = tic;
        while vxc.NumBytesAvailable == 0
            assert(toc(timer)<distance/speed+5,'VXC motion timed out. Check physical Stop.');
            pause(0.01);
        end
        assert(readByte(vxc)==double('^'),'VXC did not confirm index completion.');
        vxc.UserData = "complete";
        send(vxc,'C');
        verifyStage(vxc,next);
        vxc.UserData = "online";
    end
    current = next;
end
end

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
% As in scanner_test, whole-step registers can round a half-step midpoint.
rounded = pos==fix(pos) & abs(pos-target)==0.5;
assert(all(pos==target | rounded),'Expected XYZ steps %s, read %s. Motion aborted.', ...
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
        % Decelerate the active index at the 1000 steps/s scan speed.
        send(vxc,'D');
        assert(readByte(vxc) == double('^'),'No stop acknowledgement.');
    end
    if vxc.UserData == "moving" || vxc.UserData == "complete"
        send(vxc,'C');
    end
    if vxc.UserData ~= "offline", restoreJog(vxc); end
catch err
    warning('velmex_scan_test:stop','Check physical Stop and controller. %s',err.message);
end
delete(vxc);
end

%% PicoScope 5000A block capture via the vendor's MATLAB prototype and SDK.
function [scope,guard] = openPico(cfg)
arch = computer('arch');
prototype = ['ps5000aMFile_' arch];
library = 'ps5000a';
if ispc
    root = fullfile(getenv('ProgramFiles'),'Pico Technology');
    driver = fullfile(root,'picosdk-ps5000a-matlab-instrument-driver-master',arch);
    if isempty(which(prototype)) && isfolder(driver)
        addpath(driver);
    end
    dll = fullfile(root,'SDK','lib','ps5000a.dll');
    if isfile(dll), library = dll; end
else
    library = 'libps5000a';
end
assert(~isempty(which(prototype)), ...
    'Add the PicoScope 5000A MATLAB driver %s folder to the MATLAB path.',arch);
assert(~libisloaded('velmexPico'),'A Velmex PicoScope connection is already open.');
loadlibrary(library,str2func(prototype),'alias','velmexPico');
try
    [status,h] = calllib('velmexPico','ps5000aOpenUnit',int16(0),[], ...
        sprintf('PS5000A_DR_%dBIT',cfg.bits));
catch err
    unloadlibrary('velmexPico');
    rethrow(err);
end
guard = onCleanup(@() closePico(h));
assert(status~=3,'velmex_scan_test:noScope', ...
    ['No PicoScope 5000A available (PicoSDK 0x03). Close the PicoScope app ' ...
     'and other connections, then check USB and power.']);
% PicoStatus.h: USB power only or a USB 3 device on a USB 2 port.
if status==hex2dec('11A') || status==hex2dec('11E')
    status = calllib('velmexPico','ps5000aChangePowerSource',h,status);
end
picoOK(status,'open scope');
scope.handle = h;
% PICO_VARIANT_INFO = 3. The second model digit gives the channel count.
[status,model] = calllib('velmexPico','ps5000aGetUnitInfo',h,blanks(64),64,int16(0),3);
picoOK(status,'read model');
assert(startsWith(model,{'52','54'}),'Unexpected scope model %s.',model);
scope.model = string(model);
picoOK(calllib('velmexPico','ps5000aSetChannel',h,0,1,'PS5000A_DC','PS5000A_2V',0),'set A');
% PicoSDK channels are zero-based. Disable every input after A.
for channel = 1:(str2double(model(2))-1)
    picoOK(calllib('velmexPico','ps5000aSetChannel',h,channel,0, ...
        'PS5000A_DC','PS5000A_5V',0),'disable unused input');
end
[status,adc] = calllib('velmexPico','ps5000aMaximumValue',h,int16(0));
picoOK(status,'read ADC scale');
assert(adc>0,'Invalid ADC scale.');
scope.maxADC = double(adc);
picoOK(calllib('velmexPico','ps5000aSetSimpleTrigger',h,0,0,0, ...
    'PS5000A_RISING',0,0),'disable trigger');
for tb = 1:100
    [status,ns,capacity] = calllib('velmexPico','ps5000aGetTimebase2', ...
        h,tb,1000,single(0),int32(0),0);
    if status~=14, break; end         % PICO_INVALID_TIMEBASE
end
picoOK(status,'select timebase');
scope.timebase = tb;
scope.dt = double(ns)*1e-9;
scope.n = round(cfg.capture_us*1e-6/scope.dt);
assert(scope.n>=3 && scope.n<=capacity,'Unsupported PicoScope capture length.');
% Keep the CH A buffer alive until capture has stopped.
scope.a = libpointer('int16Ptr',zeros(scope.n,1,'int16'));
picoOK(calllib('velmexPico','ps5000aSetDataBuffer',h,0,scope.a,scope.n,0,0),'buffer A');
end

function v = capturePico(scope)
h = scope.handle;
picoOK(calllib('velmexPico','ps5000aRunBlock',h,0,scope.n,scope.timebase, ...
    int32(0),0,[],[]),'arm scope');
timer = tic;
while true
    [status,ready] = calllib('velmexPico','ps5000aIsReady',h,int16(0));
    picoOK(status,'check capture');
    if ready, break; end
    assert(toc(timer)<5,'Untriggered CH A capture timed out. Check the PicoScope connection.');
    pause(0.005);
end
[status,count,overflow] = calllib('velmexPico','ps5000aGetValues',h,0, ...
    uint32(scope.n),1,0,0,int16(0));
picoOK(status,'read block');
picoOK(calllib('velmexPico','ps5000aStop',h),'stop scope');
assert(count==scope.n,'Incomplete PicoScope block.');
assert(bitand(double(overflow),1)==0,'PicoScope overflow. Check the CH A +/-2 V input range.');
v = double(scope.a.Value(:)) * (2/scope.maxADC);
end

function picoOK(status,operation)
assert(status==0,'PicoScope failed to %s (status 0x%X).',operation,status);
end

function closePico(h)
if h>0
    calllib('velmexPico','ps5000aStop',h);
    status = calllib('velmexPico','ps5000aCloseUnit',h);
    if status~=0
        warning('velmex_scan_test:close','PicoScope close status 0x%X.',status);
    end
end
unloadlibrary('velmexPico');
end
