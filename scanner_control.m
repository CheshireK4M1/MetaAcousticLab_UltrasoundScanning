% SCANNER_CONTROL  Serpentine XY scan with a Velmex VXM and GPIB lock-in.
% Requires Instrument Control Toolbox, a VISA driver and a GPIB adapter.
% Check visadevlist and serialportlist("available") before connecting.
% For the lab VXC and PicoScope, use tests/velmex_scan_test.m instead.
% Verify the entire travel path, limits and cables. Stay at the physical
% Stop button and emergency cutoff. The position registers cannot detect slip.

stagePort = "COM3";
stageBaud = 9600;                    % Original VXM controller
lockInAddress = "GPIB0::8::INSTR";   % NI board 0, primary address 8

% Scan distances in meters. Point counts include the starting position.
steps_per_meter = 200000;
X_scan_dist = 0.6;
X_step = 200;
X_move_resolution = X_step/steps_per_meter;
X_n = round(X_scan_dist/X_move_resolution);
X_speed = 2000;                       % steps/s

Y_scan_dist = 0.6;
Y_step = 200;
Y_move_resolution = Y_step/steps_per_meter;
Y_n = round(Y_scan_dist/Y_move_resolution);
Y_speed = 2000;

time_break_measure = 1;              % seconds before and after a measurement
time_break_tbd = 1.5;                % replaces the first post-measurement pause

% The scan visits one XY plane. Z stays fixed.
Ntot = X_n*Y_n;
steps = [X_step Y_step];
speeds = [X_speed Y_speed];
validateattributes([X_n Y_n steps],{'double'},{'positive','integer','finite'});
validateattributes(speeds,{'double'},{'positive','integer','<=',2000});
travel_mm = ([X_n Y_n]-1).*steps * 1000/steps_per_meter;
fprintf('%d x %d points. Travel from start: X +%g mm, Y +%g mm, then return.\n', ...
    X_n,Y_n,travel_mm(1),travel_mm(2));
assert(~isempty(which('visadev')), ...
    'This lock-in scan needs Instrument Control Toolbox (visadev) and a VISA driver.');
if any(speeds > 1000)
    warning('scanner_control:speed', ...
        'The original scan exceeds the recommended 5 mm/s. Check the load and speeds.');
end
assert(strcmp(input('Verify clearance and limit switches. Type SCAN to begin: ','s'),'SCAN'), ...
    'Scan cancelled before connecting to hardware.');

started = tic;
Results = scanXY(stagePort,stageBaud,lockInAddress,X_n,Y_n,steps,speeds, ...
    time_break_measure,time_break_tbd);
COUNT = size(Results,1);
DATA = struct('date',char(datetime('today','Format','dd-MMM-yyyy')), ...
    'NX',X_n,'X_step',X_step,'NY',Y_n,'Y_step',Y_step, ...
    'Amp',Results(:,1),'Pha',Results(:,2));
save('Stop_Mbot_twist9_48x48_17000Hz_res_500_Jun5.mat','DATA');
fprintf('Saved %d measurements in %.1f seconds.\n',COUNT,toc(started));

function results = scanXY(port,baud,address,nx,ny,steps,speeds,settle,firstPause)
% Function scope ensures cleanup on normal exit, errors and Ctrl+C.
lockIn = visadev(address);
lockInGuard = onCleanup(@() delete(lockIn));
id = writeread(lockIn,"*IDN?");
assert(~isempty(id) && strlength(strtrim(id))>0,'No lock-in identification received.');
fprintf('Lock-in: %s\n',id);

vxm = serialport(port,baud,"Timeout",3);
vxm.UserData = "offline";
stageGuard = onCleanup(@() releaseStage(vxm));
configureTerminator(vxm,"CR");
flush(vxm);
expectStatus(vxm,'J');
vxm.UserData = "online";
send(vxm,'F');
expectStatus(vxm,'R');
% VXM M reports unused program bytes. Never clear a preloaded program.
assert(readNumber(vxm,'M') == 256,'VXM program memory is not empty.');
origin = [readNumber(vxm,'X') readNumber(vxm,'Y')];
position = origin;

results = zeros(nx*ny,2);
count = 0;
for row = 1:ny
    if row > 1
        position(2) = moveAxis(vxm,2,position(2),steps(2),speeds(2));
    end
    dx = (-1)^(row-1)*steps(1);
    for col = 1:nx
        if col > 1
            position(1) = moveAxis(vxm,1,position(1),dx,speeds(1));
        end
        pause(settle);
        count = count + 1;
        amp = str2double(writeread(lockIn,"OUTP?3"));
        phase = str2double(writeread(lockIn,"OUTP?4"));
        assert(isscalar(amp) && isscalar(phase) && isreal(amp) && isreal(phase) && ...
            isfinite(amp) && isfinite(phase),'Invalid lock-in reading at point %d.',count);
        results(count,:) = [amp phase];
        if count == 1
            pause(firstPause);
        else
            pause(settle);
        end
    end
    fprintf('Completed row %d of %d (%d readings).\n',row,ny,count);
end

% Return Y then X only after a complete scan. Never issue a zero index.
for axis = [2 1]
    delta = origin(axis)-position(axis);
    if delta ~= 0
        moveAxis(vxm,axis,position(axis),delta,speeds(axis));
    end
end
end

function target = moveAxis(vxm,axis,current,delta,speed)
names = 'XY';
target = current + delta;
expectStatus(vxm,'R');
vxm.UserData = "moving";
send(vxm,sprintf('C,S%dM%d,I%dM%d,R',axis,speed,axis,delta));
% A full return can exceed 60 seconds. Wait for completion on every move.
timer = tic;
deadline = abs(delta)/speed + 5;
while vxm.NumBytesAvailable == 0
    assert(toc(timer)<deadline,'Timed out waiting for %c motion.',names(axis));
    pause(0.02);
end
assert(readByte(vxm)=='^','Unexpected VXM motion reply.');
send(vxm,'C');
expectStatus(vxm,'R');
vxm.UserData = "online";
actual = readNumber(vxm,names(axis));
assert(actual==target,'%c stopped at %g steps, expected %g. Check limits and Stop.', ...
    names(axis),actual,target);
end

function value = readNumber(vxm,cmd)
send(vxm,cmd);
value = str2double(readline(vxm));
assert(isscalar(value) && isreal(value) && isfinite(value) && value==fix(value), ...
    'Invalid VXM response to %s.',cmd);
end

function expectStatus(vxm,expected)
send(vxm,'V');
status = readByte(vxm);
assert(status==expected,'VXM status %c, expected %c.',status,expected);
end

function reply = readByte(vxm)
reply = char(read(vxm,1,"uint8"));
assert(~isempty(reply),'VXM response timed out.');
end

function send(vxm,cmd)
% Immediate VXM commands have no trailing newline.
write(vxm,uint8(cmd),"uint8");
end

function releaseStage(vxm)
% An interrupted scan must not initiate any recovery moves.
try
    if vxm.UserData == "moving"
        send(vxm,'K');
        assert(readByte(vxm)=='^','No VXM stop acknowledgement.');
        send(vxm,'C');
    end
    if vxm.UserData ~= "offline"
        send(vxm,'Q');
        expectStatus(vxm,'J');
    end
catch err
    warning('scanner_control:cleanup','Check the stage and physical Stop. %s',err.message);
end
delete(vxm);
end
