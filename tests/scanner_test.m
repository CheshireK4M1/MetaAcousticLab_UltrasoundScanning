function scanner_test(mode, port)
%SCANNER_TEST Measure one negative-to-positive traverse per axis (X, Y, Z).
%   scanner_test                   Preview only, no serial connection.
%   scanner_test("check")          Read all three configurations and limits.
%   scanner_test("run")            Measure and park just off X-, at Y/2 and Z/2.
%   scanner_test("calibrate")      Same path, seek + slowly without prior spans.
%   scanner_test("releaseX")       Only release X- from verified zero. Returns
%                                  X_park_mm in the workspace. No homing.
%   scanner_test("run","COM3")     Override the default lab Mac port.
%
% "run" uses scanner_spans.mat beside this file to plan the slowdown before
% each + switch. Without a file the + search is slow. Use "calibrate" after
% moving switches to measure new spans without relying on the previous ones.
% Successful "run" and "calibrate" calls replace scanner_spans.mat with the
% same five results published to the base workspace: scanner_spans,
% X_span_mm, Y_span_mm, Z_span_mm and X_park_mm. Other modes leave it alone.
% X zero stays at X-. Final_mm records the positive X parking offset.
% Verify switches, load support and clearances before motion.
%
% Recommended maximum for testing and operation on this scanner: 5 mm/s.
% 10 mm/s is generally not recommended for testing or routine operation.
% One supervised run passed at this speed. It remains the absolute test limit.
% At 10 mm/s, excessive load or sustained operation can lead to stalls,
% overheating and possible motor damage. At 20 mm/s, X made abnormal noise
% and the position register disagreed with the next homing check.
% Supervise at the Stop button and emergency power cutoff. Stop decelerates.
% Disconnecting USB cannot stop an index already running.
%
% See docs/velmex/Velmax_Spec_Summary.pdf and VXC manual pp. 25-29, 58-60,
% 65, 71-76 and 116. Limit switches define the endpoints, never hard stops.

arguments
    mode (1,1) string {mustBeMember(mode,["preview","check","calibrate","run","releaseX"])} = "preview"
    port (1,1) string = "/dev/cu.usbmodem00047414941"
end

names = 'XYZ';
motorTypes = 'FEE';                 % VML341, VML232, VML232
stepsPerMM = 200;                   % M02 screw, 5 um per VXC integer step
maxSteps = [762 762 635] * stepsPerMM; % Design travel caps, not measured spans
cfg.travel = 5 * stepsPerMM;        % Recommended maximum 5 mm/s (1000 steps/s)
cfg.approach = 800;                 % Same 4 mm/s for every switch contact (p. 76)
cfg.backoff = 2 * stepsPerMM;       % Check that a switch opens and releases
cfg.releaseStep = 0.05 * stepsPerMM; % Check X- every 0.05 mm, up to cfg.backoff
cfg.releaseSpeed = 1 * stepsPerMM;  % Release at 1 mm/s
cfg.margin = 15 * stepsPerMM;       % Leave this much for the slow approach
cfg.runout = 0.5 * stepsPerMM;      % Keep planned deceleration past contact
cfg.tolerance = 10;                 % 0.05 mm maximum endpoint discrepancy

% Reject a speed change above the test ceiling before opening the port.
assert(cfg.travel > 0 && cfg.travel <= 10*stepsPerMM, ...
    'Travel speed must be positive and at most 10 mm/s. Recommended maximum is 5 mm/s.');
assert(cfg.approach > 0 && cfg.approach <= 1000 && ...
    cfg.releaseSpeed > 0 && cfg.releaseSpeed <= cfg.approach, ...
    'Invalid homing or release speed. Maximum homing speed is 1000 steps/s.');
if cfg.travel > 5*stepsPerMM
    warning('scanner_test:speed', ...
        'Travel exceeds the recommended maximum of 5 mm/s. 10 mm/s is generally not recommended.');
end

% Prior measurements only bound the fast traverse and the slow search.
% Every reported span and midpoint comes from this run's switch contact.
prior = zeros(1,3);
spanFile = fullfile(fileparts(mfilename('fullpath')), 'scanner_spans.mat');
if mode == "run" || mode == "preview"
    if isfile(spanFile)
        saved = load(spanFile, 'X_span_mm', 'Y_span_mm', 'Z_span_mm');
        for m = 1:3
            mm = saved.([names(m) '_span_mm']);
            validateattributes(mm, {'double'}, {'scalar','real','finite','positive'});
            prior(m) = round(mm * stepsPerMM);
        end
        assert(all(prior > 2*cfg.backoff & prior <= maxSteps), ...
            'Invalid saved spans. Check scanner_spans.mat or use calibrate mode.');
    else
        fprintf('No saved spans. Seeking positive switches at approach speed.\n');
    end
end
if mode == "preview"
    fprintf('Preview only. X, then Y, then Z. Home, measure once to +, report, park.\n');
    fprintf('Interior travel %g mm/s, homing and switch approaches %g mm/s.\n', ...
        cfg.travel/stepsPerMM, cfg.approach/stepsPerMM);
    fprintf('Finish just clear of X- (0.05 mm steps), Y midpoint and Z midpoint.\n');
    return
end

vxc = serialport(port, 57600, "Timeout", 3);
configureTerminator(vxc, "CR");
flush(vxc);
assert(status(vxc) == 'J', 'Expected idle Jog mode. Check the controller.');
vxc.UserData = "checking";
cleanup = onCleanup(@() releaseController(vxc));
send(vxc, 'F');
assert(status(vxc) == 'R', 'VXC did not enter ready mode.');
checkConfiguration(vxc, motorTypes);
for m = 1:3
    reportPosition(vxc, m);
end
if mode == "check"
    return
end
if mode == "releaseX"
    offset = releaseX(vxc, cfg);
    clear cleanup
    assignin('base', 'X_park_mm', offset/stepsPerMM);
    fprintf('X- released. X parked at %.3f mm from switch zero.\n', offset/stepsPerMM);
    return
end

span = zeros(3,1);
final = zeros(3,1);
for m = 1:3
    fprintf('\n%c homing to negative switch.\n', names(m));
    homeAxis(vxc, m, maxSteps(m), cfg);
    fprintf('%c measuring to positive switch.\n', names(m));
    span(m) = measureSpan(vxc, m, prior(m), maxSteps(m), cfg);
    assert(span(m) > 2*cfg.backoff && span(m) <= maxSteps(m), ...
        'Invalid %c span: %g steps.', names(m), span(m));
    fprintf('%c measured span %.3f mm (%g steps).\n', names(m), span(m)/stepsPerMM, span(m));

    if m == 1
        returnToOrigin(vxc, m, span(m), maxSteps(m), cfg);
        final(m) = releaseX(vxc, cfg);
    else
        final(m) = span(m)/2;       % Absolute indexes permit half steps
        moveInside(vxc, m, final(m), cfg.travel);
    end
    fprintf('%c parked at %.4f mm.\n', names(m), final(m)/stepsPerMM);
end

% Recheck all axes after the last move, before publishing any results.
for m = 1:3
    [position, limits] = reportPosition(vxc, m);
    checkInterior(m, position, limits, final(m));
end
% Require a confirmed return to Jog mode before replacing the calibration.
restoreJog(vxc);
clear cleanup
results = table(span, span/stepsPerMM, final/stepsPerMM, ...
    'VariableNames', {'Span_steps','Span_mm','Final_mm'}, 'RowNames', {'X','Y','Z'});
data.scanner_spans = results;
data.X_park_mm = results.Final_mm(1);
for m = 1:3
    data.([names(m) '_span_mm']) = results.Span_mm(m);
end
fields = fieldnames(data);
for k = 1:numel(fields)
    assignin('base', fields{k}, data.(fields{k}));
end
disp(results)
saveSpans(spanFile, data);
end

function saveSpans(spanFile, data)
% Stage and verify the complete file beside the previous good calibration.
pending = [tempname(fileparts(spanFile)) '.mat'];
cleanup = onCleanup(@() discardPending(pending));
save(pending, '-struct', 'data');
assert(isequal(load(pending), data), 'Could not verify saved scanner results.');
assert(~isfolder(spanFile), 'Expected a MAT file at %s.', spanFile);
movefile(pending, spanFile);
fprintf('Saved scanner results to %s\n', spanFile);
end

function discardPending(pending)
if isfile(pending)
    delete(pending);
end
end

function checkConfiguration(vxc, motorTypes)
% Reject unsafe/unexpected setup before the first move. Never change
% motor settings, run associated programs or erase a preloaded program.
expect(vxc, 'getDM,', '1');         % Standard direction, no startup program
expect(vxc, 'getI,', '7');          % Stop enabled
expect(vxc, 'PM,', '0');
expect(vxc, 'PMA,', '0');
expect(vxc, 'Mem,', '256');
for m = 1:3
    expect(vxc, sprintf('getMT%dM=,',m), motorTypes(m));
    expect(vxc, sprintf('getL%dM,',m), '1');  % Normally closed limits
    expect(vxc, sprintf('getHS%dM,',m), '0'); % No independent home input
    expect(vxc, sprintf('getK%dM,',m), '0');  % No backlash compensation
end
end

function expect(vxc, query, wanted)
reply = queryLine(vxc, query);
assert(strcmp(reply, wanted), '%s returned "%s", expected "%s".', query, reply, wanted);
end

function homeAxis(vxc, m, cap, cfg)
% Confirm release and repeatable contact before defining the origin.
if axisLimits(vxc,m) ~= 1
    incremental(vxc, m, -cap, cfg.approach);
end
coarse = confirmSwitch(vxc, m, -1);
incremental(vxc, m, cfg.backoff, cfg.approach);
checkInterior(m, axisPosition(vxc,m), axisLimits(vxc,m), coarse+cfg.backoff);
incremental(vxc, m, -(cfg.backoff+cfg.runout), cfg.approach);
position = confirmSwitch(vxc, m, -1);
checkRepeat(m, position, coarse, cfg.tolerance);
zeroAtMinus(vxc, m, cfg);
end

function span = measureSpan(vxc, m, prior, cap, cfg)
% One outward pass. Never infer switch contact from a completed index.
startSlow = max(0, prior - cfg.margin);
if startSlow > 0
    moveInside(vxc, m, startSlow, cfg.travel);
end
if prior > 0
    cap = min(cap, prior + cfg.runout);
end
incremental(vxc, m, cap - startSlow, cfg.approach);
span = confirmSwitch(vxc, m, 1);
end

function returnToOrigin(vxc, m, span, cap, cfg)
% Only X returns to its negative switch after the measurement.
margin = min(cfg.margin, span);
if span > margin
    moveInside(vxc, m, margin, cfg.travel);
end
distance = margin + min(cfg.runout, cap-span);
incremental(vxc, m, -distance, cfg.approach);
actual = confirmSwitch(vxc, m, -1);
checkRepeat(m, actual, 0, cfg.tolerance);
zeroAtMinus(vxc, m, cfg);
end

function offset = releaseX(vxc, cfg)
% Keep the switch as zero. Only move X+ while X- is still asserted.
assert(axisPosition(vxc,1) == 0 && axisLimits(vxc,1) == 1, ...
    'Release requires X at verified zero with only X- active.');
assert(cfg.releaseStep > 0 && cfg.backoff <= 400, 'Invalid X release bounds.');
for offset = cfg.releaseStep:cfg.releaseStep:cfg.backoff
    assert(axisLimits(vxc,1) == 1, 'X limit state changed before release step.');
    incremental(vxc, 1, cfg.releaseStep, cfg.releaseSpeed);
    assert(axisPosition(vxc,1) == offset, 'Unexpected X position during release.');
    limits = axisLimits(vxc,1);
    assert(limits ~= 2, 'Unexpected positive X limit during release.');
    if limits == 0
        pause(0.25);
        checkInterior(1, axisPosition(vxc,1), axisLimits(vxc,1), offset);
        return
    end
end
error('X- did not release within the 2 mm bound. Check the switch and wiring.');
end

function checkRepeat(m, actual, reference, tolerance)
names = 'XYZ';
assert(abs(actual-reference) <= tolerance, ...
    '%c switch tripped at %g steps. Expected %g +/- %g. Check for slip or switch movement.', ...
    names(m), actual, reference, tolerance);
end

function position = confirmSwitch(vxc, m, direction)
names = 'XYZ';
signs = '-+';
expected = (direction+3)/2;         % Negative = bit mask 1, positive = 2
[position, limits] = reportPosition(vxc,m);
assert(limits == expected, ...
    '%c%c inactive at %g steps. Stopping without re-zeroing.', names(m), signs(expected), position);
pause(0.25);
assert(axisLimits(vxc,m) == expected, '%c%c did not stay active.', names(m), signs(expected));
end

function zeroAtMinus(vxc, m, cfg)
assert(axisLimits(vxc,m) == 1, 'Negative switch inactive. Refusing to zero motor %d.', m);
runIndex(vxc, m, sprintf('IA%dM-0',m), 0, cfg.approach);
assert(axisPosition(vxc,m) == 0 && axisLimits(vxc,m) == 1, 'Cannot verify motor %d zero.', m);
end

function moveInside(vxc, m, target, speed)
previous = axisPosition(vxc,m);
assert(target > 0, 'Interior targets must be positive.');
runIndex(vxc, m, sprintf('IA%dM%.1f',m,target), abs(target-previous), speed);
checkInterior(m, axisPosition(vxc,m), axisLimits(vxc,m), target);
end

function checkInterior(m, actual, limits, target)
names = 'XYZ';
assert(limits == 0, '%c limit still active at interior target %g.', names(m), target);
% Registers can report whole steps even for a fractional index.
assert(actual == target || (actual == fix(actual) && abs(actual-target) < 1), ...
    '%c stopped at %g steps instead of %g. Test aborted.', names(m), actual, target);
end

function incremental(vxc, m, delta, speed)
assert(delta ~= 0 && delta == fix(delta), 'Invalid incremental move.');
runIndex(vxc, m, sprintf('I%dM%d',m,delta), abs(delta), speed);
end

function runIndex(vxc, m, index, steps, speed)
% One index per program. Wait for completion before all position reads.
assert(status(vxc) == 'R', 'VXC is not ready.');
vxc.UserData = "running";
send(vxc, sprintf('C,S%dM%d,%s,R', m, speed, index));
started = tic;
deadline = steps/speed + 5;
while vxc.NumBytesAvailable == 0
    if toc(started) > deadline
        error('Timeout waiting for %s. Check VXC and limits.', index);
    end
    pause(0.05);
end
assert(readByte(vxc) == double('^'), 'VXC fault or unexpected reply during %s.', index);
vxc.UserData = "complete";
send(vxc, 'C');                    % Prevent front-panel replay
assert(status(vxc) == 'R', 'VXC did not return to ready after %s.', index);
end

function [position, limits] = reportPosition(vxc, m)
names = 'XYZ';
limits = axisLimits(vxc,m);
position = axisPosition(vxc,m);
fprintf('%c register: %.1f steps. Negative active: %d. Positive active: %d.\n', ...
    names(m), position, limits == 1, limits == 2);
end

function bits = axisLimits(vxc,m)
send(vxc, sprintf('get?%dM,',m));
raw = readByte(vxc);
assert(raw <= 7, 'Unexpected limit byte %d for motor %d.', raw, m);
bits = bitand(raw,3);
assert(bits ~= 3, 'Both limits active on motor %d. Check switch cable.', m);
end

function position = axisPosition(vxc,m)
names = 'XYZ';
reply = queryLine(vxc,names(m));
assert(~isempty(regexp(reply, '^[+-]?\d+(\.\d)?$', 'once')), ...
    'Invalid %c position: "%s".', names(m), reply);
position = str2double(reply);
end

function reply = queryLine(vxc, command)
send(vxc, command);
line = readline(vxc);
assert(~isempty(line), 'No reply to %s.', command);
reply = char(strtrim(line));
end

function value = status(vxc)
send(vxc, 'V');
value = char(readByte(vxc));
end

function value = readByte(vxc)
value = read(vxc, 1, "uint8");
assert(~isempty(value), 'VXC reply timed out.');
end

function send(vxc, command)
write(vxc, uint8(command), "uint8");
end

function restoreJog(vxc)
if vxc.UserData ~= "released"
    send(vxc, 'Q');
    assert(status(vxc) == 'J', 'Jog mode not confirmed.');
    vxc.UserData = "released";
end
end

function releaseController(vxc)
% Also called on errors and Ctrl+C. Never attempt a recovery move.
try
    if vxc.UserData == "running"
        send(vxc, 'K');            % Interrupt the current program immediately
        assert(readByte(vxc) == double('^'), 'No stop acknowledgement.');
        send(vxc, 'C');
    end
    restoreJog(vxc);
catch err
    warning('scanner_test:cleanup', ...
        'Check the controller and use physical Stop if moving. %s', err.message);
end
delete(vxc);
end
