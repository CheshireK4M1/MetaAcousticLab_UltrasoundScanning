function xyz_hydrophone_gui_v6
% Checkpoint 6. The banner reports the return, zero and controller position.
% View max inspects a saved measurement. It never moves the stage.
% Start in XZ, then search Y and refine XYZ within the approved box.
% After the selected refinements, sample a fresh 3-by-3-by-3 grid at
% 0.050 mm or finer. Keep that spacing for the final neighbour check.
% With Y locked the final grid is 3-by-3 in XZ. Zero refinements skips it.
% Positive Y points toward the transducer. It cannot exceed start + 3 mm.
% Negative Y can be extended separately. All motion stays inside approved bounds.
% Locate the beam by coherent tone, then target the highest supported
% gated P2P in the final grid and its neighbour checks.
% Require stable P2P, tone and arrival time on the approved return before zeroing.
% Y limits apply only to Find Focus. Manual moves and Auto scan are separate.
% Focus defaults are for a 4 MHz, 20-cycle burst. Set the direct arrival
% gate and check the physical scan envelope before starting.
% Start with the original GUI closed. No external scan helper.
% The stage STOP does not stop a separate Verasonics transmitter.
% Control an Arduino XYZ stage and a PicoScope 5000A hydrophone in one window.
% MATLAB R2020b or newer, Instrument Control Toolbox and Pico's MATLAB driver.
% Upload xyz_stage.ino v4 once. Close Serial Monitor and the PicoScope app.
% Run with PS5000aConfig.m and the driver on the MATLAB path.
%
% CH A receives the hydrophone signal. Connect ONE timing output to CH B:
% Verasonics Trigger Out or the function generator's burst Sync / Trigger Out.
% Use one edge per transmitted burst within the +/-5 V input range. Verify the
% edge timing, level and pulse count with Find Trigger before scanning.
% The source label records the cable choice. It does not control the generator.

% User settings
C.port          = 'COM5';   % Arduino port
C.preTime_s     = 0;        % Time recorded before the trigger
C.triggerV      = 1.5;      % Initial CH B threshold in volts
C.bits          = 12;       % PicoScope resolution
C.fftMHz        = [0.5 10]; % Initial display only
C.confirmMm     = 10;       % Confirm longer manual moves
C.saveDir       = fullfile(pwd, 'hydrophone_data');
C.preview_s     = 0.20;     % Limit live redraws only. Every capture is saved.
% -------------------------------------------------

S.stage = []; S.scope = []; S.block = []; S.enum = [];
S.busy = false; S.stopReq = false; S.closing = false;
S.seq = mod(floor(posixtime(datetime('now'))), 1e6) + 1; % Vary command IDs across sessions
S.speed = NaN;                         % Synchronize speed on the first move
S.jogging = false; S.queue = {};       % Queue short jogs in arrival order
S.pos = [0 0 0]; S.dt = []; S.nPre = 0;
S.focus = [];
S.focusRunning = false;
S.resultVisible = false;
S.positionKnown = false;
S.logID = -1;
S.pending = [];
S.fftRange = C.fftMHz;
S.fftShot = [];
S.fftDt = [];
S.lastDraw = [];
S.time_s = [];

% Reuse this window without resetting connections owned by other applications.
existing = findall(groot, 'Type', 'figure', 'Tag', 'xyz_hydrophone_gui');
if ~isempty(existing)
    if ~isappdata(existing(1),'checkpoint6')
        error('xyz:previous','Close the other hydrophone GUI before starting v6.');
    end
    figure(existing(1));
    return
end

ui = buildUI();

%% Controls and plots
    function h = buildUI()
        h.fig = uifigure('Name', 'XYZ + Hydrophone  |  v6', 'Tag', 'xyz_hydrophone_gui', 'Position', [80 40 1150 830], ...
            'CloseRequestFcn', @(~,~) onClose());
        setappdata(h.fig,'checkpoint6',true);
        root = uigridlayout(h.fig, [2 2]);
        root.ColumnWidth = {354, '1x'};
        root.RowHeight = {'1x', 24};

        sidebar = uigridlayout(root, [2 1]);
        sidebar.Padding = [0 0 0 0];
        sidebar.RowHeight = {'1x', 48};
        left = uigridlayout(sidebar, [3 1]);
        left.RowHeight = {222, 311, 162};
        left.Padding = [0 0 0 0];
        left.Scrollable = 'on';

        % Stage
        g = uigridlayout(uipanel(left, 'Title', 'XYZ stage'), [6 3]);
        g.RowHeight = repmat({26}, 1, 6); g.RowSpacing = 4;
        ports = cellstr(serialportlist("all"));
        if ~any(strcmpi(ports, C.port)), ports = [{C.port}; ports(:)]; end
        h.port = uidropdown(g, 'Items', ports(:)', 'Editable', 'on', 'Value', C.port);
        h.stageBtn = uibutton(g, 'Text', 'Connect', ...
            'ButtonPushedFcn', @(~,~) runSafely(@connectStage));
        uibutton(g, 'Text', 'Zero here', 'ButtonPushedFcn', @(~,~) runSafely(@zeroStage));
        uilabel(g, 'Text', 'Step (mm)');
        h.step = uieditfield(g, 'numeric', 'Value', 1, 'Limits', [0.002 100]);
        uilabel(g, 'Text', '');
        uilabel(g, 'Text', 'Speed');
        h.speed = uidropdown(g, 'Items', {'Original','20 mm/s','10 mm/s','5 mm/s'}, ...
            'ItemsData', [0 20 10 5], 'Value', 0);
        uilabel(g, 'Text', '');
        names = 'XYZ';
        h.pos = gobjects(1, 3);
        for a = 1:3
            uibutton(g, 'Text', [names(a) ' -'], ...
                'ButtonPushedFcn', @(~,~) jogButton(names(a), -1));
            h.pos(a) = uilabel(g, 'Text', '-', 'HorizontalAlignment', 'center', ...
                'FontWeight', 'bold');
            uibutton(g, 'Text', [names(a) ' +'], ...
                'ButtonPushedFcn', @(~,~) jogButton(names(a), 1));
        end

        % Hydrophone
        g = uigridlayout(uipanel(left, 'Title', 'Hydrophone (PicoScope)'), [9 2]);
        g.RowHeight = repmat({26}, 1, 9); g.RowSpacing = 4;
        h.scopeBtn = uibutton(g, 'Text', 'Connect', ...
            'ButtonPushedFcn', @(~,~) runSafely(@connectScope));
        uibutton(g, 'Text', 'Measure Here', 'ButtonPushedFcn', @(~,~) runSafely(@measureHere));
        uilabel(g, 'Text', 'CH B cable source');
        h.source = uidropdown(g, 'Items', {'Verasonics','Function generator'}, ...
            'Tooltip', 'Record which output is wired to CH B. Use one sync pulse per burst.');
        uilabel(g, 'Text', 'Trigger edge');
        h.edge = uidropdown(g, 'Items', {'Rising','Falling'}, ...
            'Tooltip', 'Select the edge that marks the start of the burst.');
        uibutton(g, 'Text', 'Find Trigger', 'ButtonPushedFcn', @(~,~) runSafely(@findTrigger));
        h.trig = uieditfield(g, 'numeric', 'Value', C.triggerV, 'Limits', [0.02 4.9], ...
            'ValueDisplayFormat', 'CH B %.2f V');
        uilabel(g, 'Text', 'CH A range (+/-)');
        h.range = uidropdown(g, ...
            'Items', {'50 mV','100 mV','200 mV','500 mV','1 V','2 V','5 V'}, ...
            'ItemsData', {'50MV','100MV','200MV','500MV','1V','2V','5V'}, 'Value', '2V');
        uilabel(g, 'Text', 'Capture length (us)');
        h.post = uieditfield(g, 'numeric', 'Value', 200, 'Limits', [1 10000]);
        uilabel(g, 'Text', 'Shots per position');
        h.shots = uispinner(g, 'RoundFractionalValues', 'on', 'Value', 3, 'Limits', [1 1000]);
        uilabel(g, 'Text', 'Preamp gain (dB)');
        h.gain = uieditfield(g, 'numeric', 'Value', 0);
        uilabel(g, 'Text', 'Save as');
        h.name = uieditfield(g, 'text', 'Tooltip', 'Leave blank to use the date and time.');

        % Automatic scan
        g = uigridlayout(uipanel(left, 'Title', 'Auto scan (uses stage step above)'), [4 2]);
        g.RowHeight = repmat({26}, 1, 4); g.RowSpacing = 4;
        uilabel(g, 'Text', 'Direction');
        h.scanDir = uidropdown(g, 'Items', {'X +','X -','Y +','Y -','Z +','Z -'});
        uilabel(g, 'Text', 'Positions');
        h.scanN = uispinner(g, 'RoundFractionalValues', 'on', 'Value', 11, 'Limits', [2 1000]);
        uilabel(g, 'Text', 'Settle time (s)');
        h.settle = uieditfield(g, 'numeric', 'Value', 0.5, 'Limits', [0 60]);
        uilabel(g, 'Text', '');
        uibutton(g, 'Text', 'Start Scan', 'ButtonPushedFcn', @(~,~) runSafely(@runScan));

        uibutton(sidebar, 'Text', 'STOP', 'FontSize', 18, 'FontWeight', 'bold', ...
            'BackgroundColor', [0.80 0.15 0.15], 'FontColor', 'w', ...
            'ButtonPushedFcn', @(~,~) requestStop());

        % Keep the scan outcome visible on Measurements as well as Find Focus.
        main = uigridlayout(root,[2 1]);
        main.Padding = [0 0 0 0]; main.RowHeight = {58,'1x'}; main.RowSpacing = 5;
        banner = uigridlayout(main,[2 1]);
        banner.Padding = [12 4 12 4]; banner.RowHeight = {26,22}; banner.RowSpacing = 2;
        banner.BackgroundColor = [0.91 0.94 0.96];
        h.outcome = uilabel(banner,'Text','Focus not checked','FontSize',16,'FontWeight','bold', ...
            'FontColor',[0.10 0.22 0.30]);
        h.location = uilabel(banner,'Text','Find Focus asks before returning. Only Return + zero resets XYZ.', ...
            'FontSize',13,'FontColor',[0.10 0.22 0.30]);
        tabs = uitabgroup(main);
        right = uigridlayout(uitab(tabs,'Title','Measurements'), [4 1]);
        right.RowHeight = {'1x',30,'1x','1x'};
        right.Padding = [0 0 0 0];
        h.axT = uiaxes(right); title(h.axT, 'Waveform');
        xlabel(h.axT, 'Time (us)'); ylabel(h.axT, 'mV'); grid(h.axT, 'on');
        fftBar = uigridlayout(right,[1 6]);
        fftBar.Padding = [6 0 6 0];
        fftBar.ColumnWidth = {112,80,18,80,74,'1x'};
        uilabel(fftBar,'Text','FFT range (MHz)','FontWeight','bold');
        h.fftMin = uieditfield(fftBar,'numeric','Value',C.fftMHz(1),'Limits',[0 Inf], ...
            'Tooltip','Lower frequency in MHz. Press Enter to apply.', ...
            'ValueChangedFcn',@(~,~) editFFT(false));
        uilabel(fftBar,'Text','to');
        h.fftMax = uieditfield(fftBar,'numeric','Value',C.fftMHz(2),'Limits',[0 Inf], ...
            'Tooltip','Upper frequency in MHz. Press Enter to apply.', ...
            'ValueChangedFcn',@(~,~) editFFT(false));
        uibutton(fftBar,'Text','Reset','ButtonPushedFcn',@(~,~) editFFT(true));
        h.fftHint = uilabel(fftBar,'Text','Display only');
        h.axF = uiaxes(right); h.axF.XLim = C.fftMHz;
        xlabel(h.axF, 'Frequency (MHz)'); ylabel(h.axF, 'mV'); grid(h.axF, 'on');
        h.axS = uiaxes(right); title(h.axS, 'Scan');
        xlabel(h.axS, 'Position (mm)'); ylabel(h.axS, 'Peak-to-peak (mV)'); grid(h.axS, 'on');

        h.wave = line(h.axT, NaN, NaN);
        h.spectrum = line(h.axF, NaN, NaN);
        h.profile = line(h.axS, NaN, NaN, 'Marker', 'o');
        h.focus = focusPanel(uitab(tabs,'Title','Find Focus'));

        h.status = uilabel(root, 'Text', 'Connect the PicoScope to measure. Connect the XYZ stage to scan.');
        h.status.Layout.Row = 2;
        h.status.Layout.Column = [1 2];
    end

%% Common controls
    function runSafely(job)
        % Run one operation at a time. Stop remains available while busy.
        if S.busy
            setStatus('Busy. Wait for the operation to finish or press STOP.');
            return
        end
        S.busy = true; S.stopReq = false;
        S.time_s = []; S.lastDraw = [];
        controls = [ui.source ui.edge ui.trig ui.range ui.post ui.shots ui.gain ...
                    ui.scanDir ui.scanN ui.settle ui.step ui.speed ui.name ui.port ...
                    ui.focus.settings];
        set(controls, 'Enable', 'off');
        try
            job();
            renderPending(true);
        catch err
            try
                renderPending(true);
            catch displayErr
                err = addCause(err,displayErr);
            end
            logLine(['Error: ' err.message]);
            if isvalid(ui.fig)
                if strcmp(err.identifier, 'xyz:stopped')
                    setStatus('Stopped locally. Use Freeze on VSX to stop transmission.');
                else
                    setStatus('Stopped because of an error.');
                    % Report the full error in the Command Window.
                    fprintf(2, '\n===== MATLAB error report =====\n');
                    fprintf(2, 'MATLAB %s\n%s\n', version, ...
                        getReport(err, 'extended', 'hyperlinks', 'off'));
                    fprintf(2, '===== End of report =====\n');
                    uialert(ui.fig, err.message, 'Error');
                end
            end
        end
        S.focusRunning = false;
        closeLog();
        set(controls, 'Enable', 'on');
        S.time_s = [];
        S.busy = false; S.jogging = false; S.queue = {};
        if S.closing, shutdown(); end
    end

    function requestStop()
        S.stopReq = true; S.queue = {};
        if S.busy && ~isempty(S.stage)
            write(S.stage, uint8('!'), 'uint8');
        end
    end

    function checkStop()
        if S.stopReq, error('xyz:stopped', 'Stopped'); end
    end

    function setStatus(txt)
        ui.status.Text = txt;
        drawnow;
    end

    function showOutcome(headline,detail,style)
        switch style
            case 'verified'
                bg = [0.84 0.96 0.89]; fg = [0.00 0.29 0.18];
            case 'attention'
                bg = [1.00 0.92 0.77]; fg = [0.42 0.18 0.02];
            otherwise
                bg = [0.91 0.94 0.96]; fg = [0.10 0.22 0.30];
        end
        ui.outcome.Parent.BackgroundColor = bg;
        ui.outcome.FontColor = fg;
        ui.location.FontColor = fg;
        ui.outcome.Text = headline;
        ui.location.Text = detail;
        ui.outcome.Tooltip = headline;
        ui.location.Tooltip = detail;
    end

    function clearOutcome()
        if S.resultVisible
            S.resultVisible = false;
            showOutcome('Stage changed   |   Focus needs rechecking', ...
                'The map and recorded positions describe the previous scan. See XYZ stage for current coordinates.','attention');
        end
    end

    function waitSeconds(sec)
        % Start the full dwell after the last confirmed move. Use its idle
        % time for the previous preview. No disk writes or motion are deferred.
        t = tic;
        renderPending(false);
        while toc(t) < sec
            checkStop();
            pause(min(0.02, max(0, sec - toc(t))));
        end
        checkStop();
    end

    function renderPending(force)
        if isempty(S.pending), return, end
        if ~force && ~isempty(S.lastDraw) && toc(S.lastDraw)<C.preview_s
            return
        end
        M = S.pending;
        S.pending = [];
        if isfield(M,'focusShotP2P')
            plotShot(M);
            if ui.focus.follow.Value
                ui.focus.index.Value = numel(S.focus.p2p);
                showTrace(ui.focus.index.Value,M);
            end
            drawField();
        else
            set(ui.profile,'XData',M.profileX,'YData',M.profileY);
            plotShot(M);
        end
        S.lastDraw = tic;
        drawnow limitrate;
    end

%% XYZ stage
    function connectStage()
        clearOutcome();
        S.positionKnown = false;
        S.stage = [];                       % Release the previous connection.
        ui.stageBtn.Text = 'Connect';
        port = ui.port.Value;
        setStatus([port ' opening...']);
        s = openPort(port, 115200);
        id = handshake(s);
        if id ~= "XYZ_STAGE 4"
            error('xyz:noreply', ['%s opened, but the firmware did not identify itself as xyz_stage.ino v4. ' ...
                'Upload v4 to the Arduino. Received "%s".'], port, id);
        end
        S.stage = s;
        logLine(sprintf('Connected to %s', port));
        S.speed = NaN;
        readPosition(command('P', 3));
        ui.stageBtn.Text = 'Reconnect';
        setStatus('Stage connected. Check the coordinates before moving.');
    end

    function s = openPort(port, baud)
        try
            s = serialport(port, baud);
        catch err
            error('xyz:open', ['Cannot open %s. Close the Arduino Serial Monitor and Plotter. ' ...
                'Check whether another MATLAB session is using this port.\n\n%s'], port, err.message);
        end
        configureTerminator(s, "LF");
        try
            setDTR(s, true);                % Required by boards with native USB, including Leonardo
        catch err
            warning('xyz:dtr', 'Could not set DTR. %s', err.message);
        end
        pause(2.5);                         % Opening the port can reboot the Arduino.
        flush(s);
    end

    function id = handshake(s)
        % Allow for differences in boot time between boards.
        id = "";
        for attempt = 1:5
            checkStop();
            writeline(s, "ID");
            t = tic;
            while toc(t) < 1
                pause(0.02);
                if s.NumBytesAvailable > 0
                    line = strtrim(string(readline(s)));
                    if startsWith(line, "XYZ_STAGE")
                        id = line;
                        pause(0.3);
                        flush(s);
                        return
                    end
                end
            end
        end
    end

    function zeroStage()
        needStage();
        if ~strcmp(uiconfirm(ui.fig,'Set the current XYZ coordinates to zero?', ...
                'Confirm zero','Options',{'Zero here','Cancel'},'DefaultOption',2,'CancelOption',2),'Zero here')
            return
        end
        checkStop();
        clearOutcome();
        readPosition(command('ZERO', 3));
        setStatus('Current position set to zero.');
    end

    function jogButton(axisName, direction)
        d = direction * ui.step.Value;
        logLine(sprintf('Jog %s %+.3f (busy %d, jogging %d)', axisName, d, S.busy, S.jogging));
        if S.busy && ~S.jogging
            setStatus('Cannot move while measuring or waiting for a trigger. Press STOP first.');
            return
        end
        if S.jogging && ~S.stopReq
            % Queue up to ten short moves while jogging.
            if abs(d) > C.confirmMm
                logLine('Long move not queued while the stage was moving.');
                ui.status.Text = 'Stage moving. Request the long move again after it stops.';
            elseif numel(S.queue) < 10
                S.queue{end+1} = {axisName, d};
            end
            return
        end
        runSafely(@() jog(axisName, d));
    end

    function jog(axisName, d)
        needStage();
        if abs(d) > C.confirmMm && ~confirmMove(sprintf('Move %s by %+.3f mm.', axisName, d))
            return
        end
        S.jogging = true;
        t = tic;
        moveBy(axisName, d);
        sec = toc(t);
        while ~isempty(S.queue)
            next = S.queue{1}; S.queue(1) = [];
            t = tic;
            moveBy(next{1}, next{2});
            sec = toc(t);
        end
        S.jogging = false;
        setStatus(sprintf('Move complete (%.2f s from command to reply).', sec));
    end

    function ok = confirmMove(msg)
        pick = uiconfirm(ui.fig, [msg ' Is the path clear?'], 'Confirm motion', ...
            'Options', {'Move', 'Cancel'}, 'DefaultOption', 2, 'CancelOption', 2);
        ok = strcmp(pick, 'Move');
    end

    function moveBy(axisName, d)
        checkStop();
        v = ui.speed.Value;
        if axisName=='Y' && S.focusRunning, v = 5; end
        if v ~= S.speed
            reply = command(sprintf('V %g', v), 3);
            if ~startsWith(reply, "OK"), error('xyz:speed', 'Could not set speed. Reply: %s', reply); end
            S.speed = v;
        end
        if v == 0, v = 25; end              % Conservative timeout estimate for the original pulse timing
        checkStop();
        clearOutcome();
        reply = command(sprintf('%s %.4f', axisName, d), 1.5*abs(d)/v + 2);
        readPosition(reply);
        if startsWith(reply, "STOPPED"), S.stopReq = true; end
        checkStop();
    end

    function reply = command(txt, limitSec)
        % Never present a previous position as the end of an unanswered move.
        if ~startsWith(txt,'V '), S.positionKnown = false; end
        % Retry a missing acknowledgement using the same sequence number.
        % The firmware recognizes the last move ID and will not repeat the move.
        S.seq = S.seq + 1;
        reply = "";
        for attempt = 1:4
            if attempt > 1, checkStop(); end
            logLine(sprintf('Sent #%d %s (attempt %d)', S.seq, txt, attempt));
            writeline(S.stage, sprintf('#%d %s', S.seq, txt));
            reply = waitFor(S.seq, 0.7, true);
            if reply ~= "", break, end
        end
        if reply == ""
            logLine('No response');
            error('xyz:noack', ['No Arduino reply after four attempts. ' ...
                'Click Reconnect.']);
        end
        if startsWith(reply, "ACK")
            ui.status.Text = sprintf('Moving: %s', txt);
            reply = waitFor(S.seq, limitSec, false);
            if reply == ""
                write(S.stage, uint8('!'), 'uint8');
                logLine('No completion message. Sent stop command.');
                error('xyz:timeout', ['The Arduino acknowledged the move but did not report completion. ' ...
                    'Check the physical position and reconnect.']);
            end
        end
    end

    function reply = waitFor(seq, limitSec, ackOk)
        % Ignore stale responses for other command IDs.
        reply = ""; t = tic;
        % A UI callback can outlast the deadline. Check for an already
        % buffered reply before retrying a command or stopping the stage.
        while true
            while S.stage.NumBytesAvailable > 0
                line = strtrim(string(readline(S.stage)));
                logLine(sprintf('Received %s', line));
                if contains(line, "BOOT")
                    S.speed = 0; S.pos = [0 0 0];
                    S.positionKnown = false;
                    clearOutcome();
                    for a = 1:3, ui.pos(a).Text = 'Unknown'; end
                    error('xyz:reboot', ['The Arduino restarted during a command. Motion stopped and the coordinates reset to zero. ' ...
                        'Check the power supply and USB cable.']);
                end
                parts = split(line);
                if numel(parts) >= 2 && str2double(parts(2)) == seq ...
                        && (ackOk || parts(1) ~= "ACK")
                    reply = line;
                    return
                end
            end
            if toc(t) >= limitSec, return, end
            pause(0.005);
        end
    end

    function readPosition(reply)
        parts = split(reply);
        if numel(parts) ~= 5 || ~any(parts(1) == ["POS" "DONE" "STOPPED"])
            error('xyz:reply', 'Unexpected Arduino reply: %s', reply);
        end
        showPosition(str2double(parts(3:5))');
    end

    function logLine(txt)
        % Lowercase append mode flushes each write. Reuse the handle per job.
        if S.logID < 0
            if ~isfolder(C.saveDir), mkdir(C.saveDir); end
            S.logID = fopen(fullfile(C.saveDir, 'stage_log.txt'), 'a', 'n', 'UTF-8');
            if S.logID < 0
                warning('xyz:log', 'Cannot open stage_log.txt in %s.', C.saveDir);
                return
            end
        end
        fprintf(S.logID, '%s  %s\n', char(datetime('now', 'Format', 'HH:mm:ss.SSS')), txt);
        if ~S.busy, closeLog(); end
    end

    function closeLog()
        if S.logID >= 0
            fid = S.logID;
            S.logID = -1;
            if fclose(fid)~=0, warning('xyz:log','Cannot close stage_log.txt.'); end
        end
    end

    function showPosition(p)
        if S.resultVisible && ~isequal(p,S.pos), clearOutcome(); end
        S.pos = p;
        S.positionKnown = all(isfinite(p));
        for a = 1:3
            ui.pos(a).Text = sprintf('%.3f mm', p(a));
        end
    end

    function needStage()
        if isempty(S.stage), error('xyz:nostage', 'Connect the stage first.'); end
    end

%% ---------- PicoScope ----------
    function connectScope()
        closeScope();
        setStatus('Connecting to PicoScope...');
        if isempty(which('PS5000aConfig'))
            error('xyz:path', ['Cannot find PS5000aConfig.m. Add the PicoScope driver folder ' ...
                'to the MATLAB path and try again.']);
        end
        S.enum = loadPicoEnums();
        S.scope = icdevice('picotech_ps5000a_generic', '');
        try
            connect(S.scope);
            set(S.scope, 'displayOutput', 0);
            configureScope();
        catch err
            closeScope();
            rethrow(err);
        end
        ui.scopeBtn.Text = 'Reconnect';
        setStatus(sprintf('PicoScope connected (%.1f MS/s)', 1/S.dt/1e6));
    end

    function configureScope()
        E = S.enum; d = S.scope;
        chA = E.enPS5000AChannel.PS5000A_CHANNEL_A;
        chB = E.enPS5000AChannel.PS5000A_CHANNEL_B;
        dc  = E.enPS5000ACoupling.PS5000A_DC;
        rA  = E.enPS5000ARange.(['PS5000A_' ui.range.Value]);
        rB  = E.enPS5000ARange.PS5000A_5V;

        requireOK(invoke(d, 'ps5000aSetChannel', chA, PicoConstants.TRUE, dc, rA, 0.0), 'Set channel');
        requireOK(invoke(d, 'ps5000aSetChannel', chB, PicoConstants.TRUE, dc, rB, 0.0), 'Set channel');
        if d.channelCount == PicoConstants.QUAD_SCOPE
            requireOK(invoke(d, 'ps5000aSetChannel', 2, PicoConstants.FALSE, 1, rB, 0.0), 'Set channel');
            requireOK(invoke(d, 'ps5000aSetChannel', 3, PicoConstants.FALSE, 1, rB, 0.0), 'Set channel');
        end
        [st, ~] = invoke(d, 'ps5000aSetDeviceResolution', C.bits);
        requireOK(st, 'Set resolution');

        % Find the fastest supported sampling interval.
        set(d, 'numPreTriggerSamples', 0);
        set(d, 'numPostTriggerSamples', 1000);
        st = PicoStatus.PICO_INVALID_TIMEBASE; tb = 0;
        while st == PicoStatus.PICO_INVALID_TIMEBASE && tb < 100
            tb = tb + 1;
            [st, ns, maxSamples] = invoke(d, 'ps5000aGetTimebase2', tb, 0);
        end
        if st ~= PicoStatus.PICO_OK
            error('xyz:timebase', 'Could not set sampling interval (status %d).', st);
        end
        S.dt = double(ns) * 1e-9;
        S.nPre = round(C.preTime_s / S.dt);
        nPost = round(ui.post.Value * 1e-6 / S.dt);
        if S.nPre + nPost > maxSamples
            error('xyz:memory', 'Capture exceeds scope memory. Shorten the capture.');
        end
        set(d, 'timebase', tb);
        set(d, 'numPreTriggerSamples', S.nPre);
        set(d, 'numPostTriggerSamples', nPost);

        trig = get(d, 'Trigger'); trig = trig(1);
        set(trig, 'autoTriggerMs', 0);
        direction = E.enPS5000AThresholdDirection.(['PS5000A_' upper(ui.edge.Value)]);
        requireOK(invoke(trig, 'setSimpleTrigger', chB, ui.trig.Value*1000, ...
            direction), 'Configure CH B trigger');
        S.block = get(d, 'Block'); S.block = S.block(1);
    end

    function waitBlock(msg)
        % Poll until triggered so STOP can cancel a wait with no time limit.
        checkStop();
        requireOK(invoke(S.block, 'ps5000aRunBlock', 0), 'Arm scope');
        t = tic; shown = 0;
        while true
            checkStop();
            [st, ready] = invoke(S.block, 'ps5000aIsReady');
            requireOK(st, 'Check capture');
            if ready, return, end
            if toc(t) > shown + 1
                shown = floor(toc(t));
                setStatus(sprintf('%s (%d s)', msg, shown));
            end
            pause(0.002);
        end
    end

    function [a, b, overflow] = readBlock(msg)
        try
            waitBlock(msg);
            [count, overflow, a, b] = invoke(S.block, 'getBlockData', 0, 0, 1, ...
                S.enum.enPS5000ARatioMode.PS5000A_RATIO_MODE_NONE);
        catch err
            try
                requireOK(invoke(S.scope, 'ps5000aStop'), 'Abort capture');
            catch stopErr
                err = addCause(err, stopErr);
            end
            rethrow(err);
        end
        requireOK(invoke(S.scope, 'ps5000aStop'), 'Stop capture');
        if count == 0 || count ~= numel(a) || count ~= numel(b)
            error('xyz:data', 'Invalid sample count from the PicoScope.');
        end
    end

    function findTrigger()
        % Read both channels without waiting for a real trigger.
        needScope();
        configureScope();
        E = S.enum; d = S.scope;
        chA = E.enPS5000AChannel.PS5000A_CHANNEL_A;
        chB = E.enPS5000AChannel.PS5000A_CHANNEL_B;
        dc  = E.enPS5000ACoupling.PS5000A_DC;
        r10 = E.enPS5000ARange.PS5000A_10V;
        requireOK(invoke(d, 'ps5000aSetChannel', chA, PicoConstants.TRUE, dc, r10, 0.0), 'Set channel');
        requireOK(invoke(d, 'ps5000aSetChannel', chB, PicoConstants.TRUE, dc, r10, 0.0), 'Set channel');

        tb = 0; ns = 0;                     % Aim for 40 ns samples over 0.2 seconds.
        set(d, 'numPreTriggerSamples', 0);
        set(d, 'numPostTriggerSamples', 1000);
        while ns < 40 && tb < 200
            tb = tb + 1;
            [st, x, capacity] = invoke(d, 'ps5000aGetTimebase2', tb, 0);
            if st == PicoStatus.PICO_OK, ns = double(x); end
        end
        if ns < 40
            error('xyz:timebase', 'No suitable interval for the trigger check.');
        end
        dt = ns * 1e-9;
        nCheck = min(round(0.2/dt), double(capacity));
        set(d, 'timebase', tb);
        set(d, 'numPreTriggerSamples', 0);
        set(d, 'numPostTriggerSamples', nCheck);
        trig = get(d, 'Trigger'); trig = trig(1);
        set(trig, 'autoTriggerMs', 1);      % Force a diagnostic capture after 1 ms.
        requireOK(invoke(trig, 'setSimpleTrigger', chB, 9500, ...
            E.enPS5000AThresholdDirection.PS5000A_RISING), 'Set diagnostic trigger');

        lo = [inf inf]; hi = [-inf -inf]; t = tic; found = false;
        while ~found && toc(t) < 30
            setStatus(sprintf('Looking for pulses on CH B. Keep the timing source running (%.0f / 30 s).', toc(t)));
            [a, b] = readBlock('Reading signals');
            aLo = double(min(a(:)))/1000; aHi = double(max(a(:)))/1000;
            a = []; %#ok<NASGU> Release CH A before processing the long CH B buffer.
            b = double(b(:))/1000;
            bLo = min(b); bHi = max(b);
            lo = min(lo, [aLo bLo]); hi = max(hi, [aHi bHi]);
            [level, edges] = triggerEdges(b, ui.edge.Value, bLo, bHi);
            found = ~isempty(edges);
            if ~found, b = []; end
        end
        info = sprintf('CH A: %.2f ~ %.2f V\nCH B: %.2f ~ %.2f V\n\n', lo(1), hi(1), lo(2), hi(2));

        if hi(2) > 5 || lo(2) < -5
            msg = [info 'CH B exceeds the +/-5 V measurement range. Check the timing output.'];
            icon = 'warning';
        elseif found
            i1 = max(1, edges(1) - round(5e-6/dt));
            i2 = min(numel(b), edges(1) + round(20e-6/dt));
            set(ui.wave, 'XData', ((i1:i2)' - edges(1))*dt*1e6, 'YData', b(i1:i2)*1000);
            title(ui.axT, 'CH B timing pulse');
            set(ui.spectrum, 'XData', NaN, 'YData', NaN);
            ui.trig.Value = level;
            msg = sprintf(['%s%d %s edge(s) in %.4g s on CH B.\n' ...
                'Threshold set to %.2f V. Check for one edge per burst before measuring.'], ...
                info, numel(edges), lower(ui.edge.Value), numel(b)*dt, level);

            icon = 'success';
        elseif hi(2) - lo(2) > 0.3
            msg = [info 'No usable edge at a positive threshold. Check pulse polarity and timing.'];
            icon = 'warning';
        elseif hi(1) - lo(1) > 0.3
            msg = [info 'Large signal on CH A but no clear trigger on CH B. ' ...
                'Check whether the timing cable is on CH A.'];
            icon = 'warning';
        else
            msg = [info 'Neither channel showed a pulse above 0.3 V. ' ...
                'Check that the timing source is active and connected to CH B, not EXT.'];
            icon = 'warning';
        end
        fprintf('\n[Find Trigger]\n%s\n', msg);
        configureScope();                   % Restore the measurement configuration.
        setStatus('Trigger check complete.');
        uialert(ui.fig, msg, 'Find Trigger', 'Icon', icon);
    end

    function M = measure(scout)
        % Keep every shot. Render only the last shot at each position.
        nShots = ui.shots.Value;
        gain = ui.gain.Value;
        gainFactor = 10^(gain/20);
        clipped = false;
        lastStatus = tic;
        M.plannedShots = nShots;
        M.earlyNoise = false;
        for k = 1:nShots
            msg = sprintf('Waiting for CH B trigger %d / %d', k, nShots);
            if k == 1 || toc(lastStatus) >= 0.1
                ui.status.Text = msg;
                lastStatus = tic;
            end
            % Pump STOP even when the counter text does not need a refresh.
            drawnow limitrate;
            arm = tic;
            [a, b, overflow] = readBlock(msg);
            M.blockElapsed_s(k) = toc(arm); % includes transfer, not a trigger timestamp
            if k == 1, V = zeros(numel(a), nShots); end
            V(:, k) = double(a(:)) / 1000 / gainFactor;
            % Keep the first 3 us on CH B for timing diagnostics.
            nb = min(numel(b),ceil(3e-6/S.dt));
            if k==1, M.triggerPrefix_V = zeros(nb,nShots); end
            M.triggerPrefix_V(:,k) = reshape(double(b(1:nb)),[],1)/1000;
            clipped = clipped || bitand(double(overflow), 1) ~= 0;
            if nargin>0 && ~clipped && nShots==3 && k==2
                % A majority of three cannot pass if neither waveform can
                % reach the SNR threshold at ANY eligible window.
                pair = struct('time_s',((0:size(V,1)-1)'-S.nPre)*S.dt, ...
                    'voltage_V',V(:,1:2),'clipped',false);
                pair = scoreBurst(pair,scout);
                if all(pair.maxSNR_dB<scout.minSNR_dB)
                    M.earlyNoise = true;
                    V = V(:,1:2);
                    M.triggerPrefix_V = M.triggerPrefix_V(:,1:2);
                    break
                end
            end
        end
        M.voltage_V   = V;                  % Rows are samples, columns are shots.
        if numel(S.time_s) ~= size(V,1)
            S.time_s = ((0:size(V,1)-1)' - S.nPre) * S.dt;
        end
        M.time_s      = S.time_s;
        M.position_mm = S.pos;
        M.range       = ui.range.Value;
        M.gain_dB     = gain;
        M.triggerSource = ui.source.Value;
        M.triggerChannel = 'B';
        M.triggerEdge = ui.edge.Value;
        M.triggerLevel_V = ui.trig.Value;
        M.clipped     = clipped;
        M.vpp_mV      = mean(max(V) - min(V)) * 1000;
        M.datetime    = datetime('now');
    end

    function editFFT(reset)
        band = [ui.fftMin.Value ui.fftMax.Value];
        if reset, band = C.fftMHz; end
        if any(~isfinite(band)) || band(1)>=band(2)
            ui.fftHint.Text = 'Enter 0 <= min < max. View unchanged.';
            return
        end
        S.fftRange = band;
        refreshFFT();
    end

    function refreshFFT()
        band = S.fftRange;
        hint = 'Display only';
        if ~isempty(S.fftShot)
            nyq = 0.5e-6/S.fftDt;
            hint = sprintf('Nyquist %.5g MHz',nyq);
            if band(2) > nyq
                band(2) = nyq;
                if band(1)>=nyq, band(1) = 0; end
                hint = sprintf('Limited to Nyquist, %.5g MHz',nyq);
            end
            [f,amp] = displaySpectrum(S.fftShot,S.fftDt,band);
            if isempty(f), hint = 'No FFT bins in range. Widen the limits.'; end
            set(ui.spectrum,'XData',f,'YData',amp*1000);
        end
        S.fftRange = band;
        ui.fftMin.Value = band(1);
        ui.fftMax.Value = band(2);
        ui.axF.XLim = band;
        ui.fftHint.Text = hint;
    end

    function plotShot(M)
        v = M.voltage_V(:, end);
        if ~strcmp(ui.axT.Title.String,'CH A waveform (last shot)')
            ui.axT.Title.String = 'CH A waveform (last shot)';
        end
        set(ui.wave, 'XData', M.time_s*1e6, 'YData', v*1000);
        S.fftShot = v;
        S.fftDt = S.dt;
        refreshFFT();
    end

    function measureHere()
        needScope();
        configureScope();
        M = measure();
        [folder, name] = newFolder('single');
        savePoint(fullfile(folder, [name '.mat']), M);
        plotShot(M);
        setStatus(sprintf('Vpp %.3f mV, saved in %s%s', M.vpp_mV, folder, clipNote(M.clipped)));
    end

    function runScan()
        needStage(); needScope();
        n = ui.scanN.Value;
        axisName = ui.scanDir.Value(1);
        a = 'XYZ' == axisName;
        d = ui.step.Value;
        if ui.scanDir.Value(end) == '-', d = -d; end
        if ~confirmMove(sprintf('Step along %s by %+.3f mm for %d positions. Total travel %+.3f mm.', ...
                axisName, d, n, d*(n-1)))
            return
        end
        configureScope();
        [folder, name] = newFolder('scan');
        P = nan(n, 3); vpp = nan(n, 1); clipped = false(n, 1);
        for k = 1:n
            if k > 1, moveBy(axisName, d); end
            waitSeconds(ui.settle.Value);
            M = measure();
            P(k,:) = M.position_mm; vpp(k) = M.vpp_mV; clipped(k) = M.clipped;
            savePoint(fullfile(folder, sprintf('%s_%03d.mat', name, k)), M);
            save(fullfile(folder, [name '_summary.mat']), 'P', 'vpp', 'clipped','-v7','-nocompression');
            S.pending = struct('profileX',P(1:k,a),'profileY',vpp(1:k), ...
                'time_s',M.time_s,'voltage_V',M.voltage_V(:,end));
            clear M
            drawnow limitrate;
            checkStop();
        end
        renderPending(true);
        setStatus(sprintf('Scan complete. Saved in %s%s', folder, clipNote(any(clipped))));
    end

    function txt = clipNote(isClipped)
        txt = '';
        if isClipped, txt = '  [Clipping detected. Increase the CH A range.]'; end
    end

    function [folder, name] = newFolder(kind)
        % Append a counter if the requested folder already exists.
        base = strtrim(regexprep(ui.name.Value, '[\\/:*?"<>|.\x00-\x1F]', '_'));
        if isempty(base)
            base = [char(datetime('now', 'Format', 'yyyyMMdd_HHmmss')) '_' kind];
        end
        name = base; k = 1;
        while isfolder(fullfile(C.saveDir, name))
            k = k + 1;
            name = sprintf('%s_%d', base, k);
        end
        folder = fullfile(C.saveDir, name);
        [ok, why] = mkdir(folder);
        if ~ok, error('xyz:mkdir', 'Cannot create save folder. %s', why); end
    end

    function needScope()
        if isempty(S.scope), error('xyz:noscope', 'Connect the PicoScope first.'); end
    end

    function closeScope()
        if ~isempty(S.scope)
            try
                disconnect(S.scope);
            catch err
                warning('xyz:cleanup', '%s', err.message);
            end
            try
                delete(S.scope);
            catch err
                warning('xyz:cleanup', '%s', err.message);
            end
        end
        S.scope = []; S.block = [];
        ui.scopeBtn.Text = 'Connect';
    end

%% Automatic focus search
    function f = focusPanel(parent)
        layout = uigridlayout(parent,[8 1]);
        layout.Padding = [10 6 10 6];
        layout.RowSpacing = 5;
        layout.RowHeight = {180,26,22,20,'1.6x',28,22,'1x'};
        settings = uigridlayout(layout,[6 6]);
        settings.Padding = [0 0 0 0];
        settings.ColumnWidth = {105,'1x','1x','1x',112,128};
        settings.RowHeight = {23,26,26,26,26,26};
        settings.RowSpacing = 5;
        settings.ColumnSpacing = 6;
        for label = {'Scan box','X','Y','Z','Refinements'}
            uilabel(settings,'Text',label{1},'FontWeight','bold');
        end
        f.levels = uispinner(settings,'Limits',[0 3],'Value',3, ...
            'RoundFractionalValues','on','Tooltip', ...
            'Halving passes before the final 0.050 mm grid. Set to 0 to skip all refinement.');
        uilabel(settings,'Text','Coarse step (mm)');
        spacing = [0.8 0.5 1.6];
        for j = 1:3
            f.step(j) = uieditfield(settings,'numeric','Limits',[0.002 50], ...
                'Value',spacing(j),'ValueDisplayFormat','%.3f');
        end
        uilabel(settings,'Text','P2P units');
        f.units = uidropdown(settings,'Items',{'mV','MPa (ONDA)'}, ...
            'Tooltip','MPa requires HNP-0400 #1529 and AH-2010 #1846 into 50 ohms. Narrowband estimate only.');
        uilabel(settings,'Text','Steps per side');
        counts = [6 6 6];
        for j = 1:3
            f.count(j) = uispinner(settings,'Limits',[double(j~=2) 10],'Value',counts(j), ...
                'RoundFractionalValues','on','Tooltip','Number of steps on EACH side of the current position.');
        end
        uilabel(settings,'Text','Tone (MHz)');
        f.freq = uieditfield(settings,'numeric','Value',4,'Limits',[0.01 100], ...
            'Tooltip','Expected burst frequency for signal detection and optional pressure conversion.');
        uilabel(settings,'Text','Arrival (us)');
        f.start = uieditfield(settings,'numeric','Limits',[0 Inf],'Value',7, ...
            'Tooltip','Earliest direct burst arrival after the CH B edge.');
        f.stop = uieditfield(settings,'numeric','Limits',[0 Inf],'Value',28, ...
            'Tooltip','End of direct arrival gate. Leave background outside the gate.');
        uilabel(settings,'Text','Start / end');
        uilabel(settings,'Text','Recheck limit');
        f.limit = uieditfield(settings,'numeric','Limits',[0 100],'Value',10, ...
            'ValueDisplayFormat','%.1f %%','Tooltip','Maximum percent change on returning to the strongest measured point.');
        uilabel(settings,'Text','Search mode','FontWeight','bold');
        f.mode = uidropdown(settings,'Items',{'Wide XYZ','Local XYZ'}, ...
            'Tooltip','Start in XZ. Y requires separate approval. Set Y steps per side to 0 for XZ only.', ...
            'ValueChangedFcn',@(~,~) focusPreset());
        f.mode.Layout.Column = [2 3];
        uilabel(settings,'Text','Y+ max 3 mm','FontWeight','bold');
        uilabel(settings,'Text','Min SNR (dB)');
        f.snr = uieditfield(settings,'numeric','Value',12,'Limits',[6 60], ...
            'Tooltip','Tone amplitude relative to off-gate background. Default 12 dB.');
        f.step(2).Limits = [0.002 0.5];
        f.step(2).Tooltip = 'Spacing between Y measurements. Individual Y moves are at most 0.1 mm.';
        f.count(2).Tooltip = 'Base steps per side. Set both Y counts to zero to stay in XZ.';
        uilabel(settings,'Text','Extra Y- steps');
        f.extra = uispinner(settings,'Limits',[0 20],'Value',0,'RoundFractionalValues','on', ...
            'Tooltip','Extend only the side away from the transducer, in whole Y sample steps.');
        hint = uilabel(settings,'Text','Y- moves away. Final step with refinement is 0.050 mm or finer.');
        hint.Layout.Column = [3 6];
        bar = uigridlayout(layout,[1 3]);
        bar.Padding = [0 0 0 0]; bar.ColumnWidth = {112,147,'1x'};
        f.run = uibutton(bar,'Text','Find Focus','FontWeight','bold', ...
            'BackgroundColor',[0.03 0.36 0.41],'FontColor','white', ...
            'ButtonPushedFcn',@(~,~) runSafely(@runFocus));
        f.early = uicheckbox(bar,'Text','Track early','Value',true, ...
            'Tooltip','When a burst is supported, follow it without finishing the wide XZ grid. Clear to check the whole plane.');
        f.settings = [f.extra f.mode f.snr f.early f.step f.count f.start f.stop f.freq f.units f.levels f.limit f.run];
        f.progress = uilabel(bar,'Text','Ready. Check travel limits and arrival gate.');
        f.best = uilabel(layout,'Text','Peak  |  Waiting for a scan','FontWeight','bold');
        f.activity = uilabel(layout,'Text','VSX runs independently. Use Freeze on Verasonics to pause transmission.');
        maps = uigridlayout(layout,[1 2]);
        maps.Padding = [0 0 0 0]; maps.ColumnSpacing = 6;
        maps.ColumnWidth = {'5x','6x'};
        labels = {'Y (mm)','Z (mm)'};
        headings = {'XY   |   Max over Z (mV P2P)','XZ   |   Max over Y (mV P2P)'};
        for j = 1:2
            ax = uiaxes(maps);
            f.map(j) = ax;
            hold(ax,'on');
            ax.YDir = 'normal'; ax.Box = 'on';
            ax.Color = [0.94 0.96 0.97];
            ax.Toolbar.Visible = 'off';
            xlabel(ax,'X (mm)'); ylabel(ax,labels{j}); title(ax,headings{j});
            colormap(ax,parula(256));
            f.field(j) = image(ax,'XData',[0 1],'YData',[0 1], ...
                'CData',zeros(2),'AlphaData',zeros(2),'CDataMapping','scaled', ...
                'ButtonDownFcn',@(src,ev) pickPoint(src,ev.IntersectionPoint));
            f.points(j) = scatter(ax,NaN,NaN,20,NaN,'filled', ...
                'MarkerEdgeColor','w','LineWidth',0.65,'HitTest','off','PickableParts','none');
            f.peak(j) = line(ax,NaN,NaN,'LineStyle','none','Marker','p', ...
                'MarkerSize',15,'MarkerFaceColor',[1 0.8 0.2],'Color','k', ...
                'HitTest','off','PickableParts','none');
            f.selected(j) = line(ax,NaN,NaN,'LineStyle','none','Marker','o', ...
                'MarkerSize',18,'Color','k','LineWidth',1.6,'HitTest','off','PickableParts','none');
            f.invalid(j) = line(ax,NaN,NaN,'LineStyle','none','Marker','x', ...
                'MarkerSize',12,'Color',[0.84 0.09 0.08],'LineWidth',2,'HitTest','off','PickableParts','none');
            layer = f.field(j);
            ax.ButtonDownFcn = @(~,ev) pickPoint(layer,ev.IntersectionPoint);
            ax.XLim = [0 1]; ax.YLim = [0 1];
        end
        colorbar(f.map(2));
        nav = uigridlayout(layout,[1 6]);
        nav.Padding = [0 0 0 0]; nav.ColumnWidth = {116,40,82,85,80,'1x'}; nav.ColumnSpacing = 5;
        f.slice = uicheckbox(nav,'Text','Slice at point','Value',false, ...
            'Tooltip','Show only the XY and XZ planes through the selected point.', ...
            'ValueChangedFcn',@(~,~) drawField());
        uilabel(nav,'Text','Point');
        f.index = uispinner(nav,'Value',1,'Limits',[1 Inf],'RoundFractionalValues','on', ...
            'Enable','off','ValueChangedFcn',@(src,~) selectPoint(src.Value));
        f.showBest = uibutton(nav,'Text','View pick','Enable','off', ...
            'Tooltip','Inspect a recording only. This does not move the stage.', ...
            'ButtonPushedFcn',@(~,~) selectPeak());
        f.follow = uicheckbox(nav,'Text','Follow','Value',true, ...
            'ValueChangedFcn',@(~,~) followPoint());
        f.legend = uilabel(nav,'Text','Star = pick    Ring = selected    x = rejected');
        f.info = uilabel(layout,'Text','Waveform  |  No position measured');
        f.trace = uiaxes(layout);
        grid(f.trace,'on'); xlabel(f.trace,'Time from trigger (us)'); ylabel(f.trace,'mV');
        f.signal = line(f.trace,NaN,NaN,'Color',[0 0.36 0.55]);
        f.lo = xline(f.trace,0,'--','Visible','off');
        f.hi = xline(f.trace,0,'--','Visible','off');
    end

    function focusPreset()
        f = ui.focus;
        switch f.mode.Value
            case 'Wide XYZ'
                spacing = [0.8 0.5 1.6]; counts = [6 6 6]; levels = 3;
            case 'Local XYZ'
                spacing = [0.4 0.25 1]; counts = [2 4 2]; levels = 2;
        end
        for j = 1:3
            f.step(j).Value = spacing(j);
            f.count(j).Value = counts(j);
        end
        f.levels.Value = levels;
        f.extra.Value = 0;
    end

    function cfg = focusSettings()
        f = ui.focus;
        cfg.ticksPerMm = 500; % xyz_stage.ino v4
        cfg.originTicks = round(S.pos*cfg.ticksPerMm);
        cfg.halfCounts = [f.count.Value];
        cfg.refinements = f.levels.Value;
        cfg.mode = f.mode.Value;
        cfg.wide = strcmp(cfg.mode,'Wide XYZ');
        cfg.extraY = f.extra.Value;
        cfg.lockY = cfg.halfCounts(2)==0 && cfg.extraY==0;
        cfg.early = f.early.Value && cfg.wide;
        cfg.tone_MHz = f.freq.Value;
        cfg.minSNR_dB = f.snr.Value;
        cfg.edgeRatio = 1.15;
        cfg.shots = ui.shots.Value;
        cfg.repeatTolerance_pct = f.limit.Value;
        raw = [f.step.Value]*cfg.ticksPerMm;
        cfg.stepTicks = round(raw);
        if cfg.shots<2
            error('xyz:shots','Use at least two shots per position for Find Focus. Three are recommended.');
        end
        if cfg.halfCounts(2)*cfg.stepTicks(2)>3*cfg.ticksPerMm
            error('xyz:y','Reduce Y spacing or base steps. Positive Y cannot exceed start + 3 mm.');
        end
        if any(abs(raw-cfg.stepTicks)>1e-6) || any(mod(cfg.stepTicks([1 3]),2^cfg.refinements)~=0) || ...
                (~cfg.lockY && cfg.stepTicks(2)<2^cfg.refinements)
            error('xyz:spacing','Use X/Z steps in multiples of %.3f mm. Y must use 0.002 mm ticks and allow all refinements.', ...
                2^cfg.refinements/cfg.ticksPerMm);
        end
        if any(cfg.halfCounts.*cfg.stepTicks > 50*cfg.ticksPerMm)
            error('xyz:box','Reduce the scan box to at most 100 mm across each axis.');
        end
        cfg.gate_us = [f.start.Value f.stop.Value];
        if cfg.gate_us(1)>=cfg.gate_us(2) || cfg.gate_us(2)>ui.post.Value
            error('xyz:gate','Set gate start < end within the capture length.');
        end
        cfg.settle_s = ui.settle.Value;
        cfg.units = 'mV';
        cfg.scale = 1e3; % gain-corrected V to mV
        if strcmp(f.units.Value,'MPa (ONDA)')
            cfg.units = 'MPa';
            cfg.calibration = fullfile(fileparts(mfilename('fullpath')),'..','..','Inventory','Bio', ...
                'Hydrophone_DATAsheet_HNP0400_SN1529', ...
                'HNP0400-1529_AH-2010-100-1846-20_xx_OndaCombineCal_20220629.txt');
            rows = readlines(cfg.calibration);
            first = find(startsWith(rows,'HEADER_END'),1);
            if isempty(first) || ~any(startsWith(rows,'ELECTRICAL_LOAD') & contains(rows,'50Ohms'))
                error('xyz:cal','Expected the combined ONDA calibration with a 50 ohm load.');
            end
            data = sscanf(strjoin(rows(first+1:end),' '),'%f',[4 Inf])';
            if size(data,1)<2 || any(diff(data(:,1))<=0) || any(data(:,3)<=0)
                error('xyz:cal','Invalid frequency or sensitivity in the ONDA calibration.');
            end
            cfg.sensitivity_V_Pa = interp1(data(:,1),data(:,3),cfg.tone_MHz,'linear');
            if ~isfinite(cfg.sensitivity_V_Pa) || cfg.sensitivity_V_Pa<=0
                error('xyz:cal','Enter a tone between %.2f and %.2f MHz.',data(1,1),data(end,1));
            end
            % Combined sensitivity includes the preamp. Recover CH A volts once.
            cfg.scale = 10^(ui.gain.Value/20) / cfg.sensitivity_V_Pa / 1e6;
        end
    end

    function runFocus()
        needStage(); needScope();
        readPosition(command('P',3));
        if any(~isfinite(S.pos)), error('xyz:pos','Unknown stage position. Reconnect.'); end
        cfg = focusSettings();
        configureScope();
        window_us = 12/cfg.tone_MHz;
        if S.dt*1e6*cfg.tone_MHz>0.25 || diff(cfg.gate_us)<window_us+S.dt*2e6 || ...
                ui.post.Value-diff(cfg.gate_us)<5*window_us
            error('xyz:gate','Allow 12 cycles inside the gate and 60 outside. Check tone, capture and sample rate.');
        end
        [lowTicks,highTicks] = scanBounds(cfg);
        lowMm = lowTicks/cfg.ticksPerMm;
        highMm = highTicks/cfg.ticksPerMm;
        span = max(S.pos-lowMm,highMm-S.pos);
        count = scanBudget(cfg);
        msg = sprintf(['Up to %d positions including recheck. Approve this scan box only.\n' ...
            'X %.3f to %.3f mm\nY %.3f to %.3f mm\nZ %.3f to %.3f mm\n' ...
            'P2P gate %.3f to %.3f us.'],count,[lowMm;highMm],cfg.gate_us);
        if strcmp(cfg.units,'MPa')
            msg = sprintf(['%s\nEstimated MPa at %.3f MHz requires ONDA #1529 + #1846 ' ...
                'with a 50 ohm load. Confirm this setup.'],msg,cfg.tone_MHz);
        end
        if cfg.lockY
            msg = sprintf('%s\nY locked at %.3f mm. This finds the best XZ point only.',msg,S.pos(2));
        else
            msg = sprintf('%s\nStart at fixed Y. Y sampling every %.3f mm requires separate approval.',msg,cfg.stepTicks(2)/cfg.ticksPerMm);
        end
        [finalTicks,finalOffsets] = finalGrid(cfg);
        if ~isempty(finalOffsets)
            if cfg.lockY
                msg = sprintf('%s\nFinal XZ grid (9 points). Steps %.3f, %.3f mm.', ...
                    msg,finalTicks([1 3])/cfg.ticksPerMm);
            else
                msg = sprintf('%s\nFinal XYZ grid (27 points). Steps %.3f, %.3f, %.3f mm.', ...
                    msg,finalTicks/cfg.ticksPerMm);
            end
        end
        msg = sprintf('%s\nLocate by %.3g MHz tone (min %.1f dB). Final target by gated P2P.',msg,cfg.tone_MHz,cfg.minSNR_dB);
        if cfg.wide && ~cfg.lockY
            msg = sprintf('%s\nStart with 9 points. Maximum includes optional Y recovery planes.',msg);
        end
        msg = sprintf(['%s\nUp to %d shots per position. A separate prompt controls return and zero.' ...
            '\nVSX transmits independently. Use Freeze on VSX to stop it.\n'],msg,cfg.shots);
        if ~confirmMove(msg), return, end
        S.focusRunning = true;
        yAllowed = false;
        checkStop();
        verifyPosition(cfg.originTicks/cfg.ticksPerMm);
        [cfg.folder,cfg.name] = newFolder('focus');
        S.focus = [];
        S.resultVisible = false;
        showOutcome('Scanning   |   No return or zero yet', ...
            'The star marks a candidate. The stage moves to the final target only after approval.','idle');
        logLine(sprintf('Focus %s started. Controller XYZ [%.3f %.3f %.3f] mm.',cfg.name,S.pos));
        f = ui.focus;
        f.showBest.Text = 'View pick';
        f.legend.Text = 'Star = pick    Ring = selected    x = rejected';
        f.follow.Value = true;
        f.index.Value = 1;
        f.index.Enable = 'off'; f.showBest.Enable = 'off';
        f.best.Text = 'Waiting for a valid measurement';
        f.info.Text = 'Waiting for the first waveform';
        set(f.field,'CData',zeros(2),'AlphaData',zeros(2),'UserData',[]);
        set(f.points,'XData',NaN,'YData',NaN,'CData',NaN);
        set([f.selected f.peak f.invalid],'XData',NaN,'YData',NaN);
        set(f.signal,'XData',NaN,'YData',NaN);
        f.lo.Visible = 'off'; f.hi.Visible = 'off';
        ylabel(f.trace,cfg.units);
        planes = {'XY','XZ'};
        for j = 1:2
            ax = f.map(j);
            title(ax,sprintf('%s   |   %s P2P',planes{j},cfg.units));
            ax.XLim = S.pos(1)+[-1 1]*span(1)*1.08;
            ax.YLim = S.pos(j+1)+[-1 1]*max(span(j+1),0.1)*1.08;
            ax.CLim = [0 1];
            [S.grid(j).x,S.grid(j).y] = meshgrid(linspace(ax.XLim(1),ax.XLim(2),180), ...
                linspace(ax.YLim(1),ax.YLim(2),140));
            set(f.field(j),'XData',ax.XLim,'YData',ax.YLim);
        end
        try
            R = focusSearch(cfg,@acquireFocus,@updateFocus,@askReturn,@zeroConfirmed);
        catch err
            if strcmp(err.identifier,'xyz:stopped')
                state = 'Stopped';
            else
                state = 'Interrupted';
            end
            f.progress.Text = state;
            f.activity.Text = err.message;
            if ~isempty(S.focus)
                S.focus.state = state;
                S.focus.note = err.message;
                try
                    reportOutcome(S.focus);
                catch saveErr
                    err = addCause(err,saveErr);
                end
            else
                showOutcome([state '   |   NO RETURN   |   NOT ZEROED'], ...
                    'No point was recorded. Check the stage readout.','attention');
            end
            rethrow(err)
        end
        reportOutcome(R);
        setStatus(sprintf('%s. Stop any active VSX train with Freeze. Saved in %s',R.state,cfg.folder));

        function choice = askReturn(result,kind)
            checkStop();
            renderPending(true);
            checkStop();
            from = result.position_mm(end,:);
            verifyPosition(from);
            if strcmp(kind,'Search Y') || strcmp(kind,'Y recovery')
                if strcmp(kind,'Y recovery')
                    intro = sprintf(['No supported burst in the initial XZ plane.\n' ...
                        'Extra XZ planes at Y offsets %s mm. Up to %d more positions.\nCheck trigger and gate first.'], ...
                        mat2str(recoveryLayers(cfg)*cfg.stepTicks(2)/cfg.ticksPerMm),result.total-numel(result.p2p));
                else
                    xz = result.position_mm(result.best,[1 3]);
                    intro = sprintf('XZ candidate at X %.3f, Z %.3f mm. Search along Y, then refine XYZ?',xz);
                end
                msg = sprintf(['%s\nY- is away. Check clearance throughout the approved box.\n' ...
                    'Y start %.3f mm. Allow absolute Y %.3f to %.3f mm?\n' ...
                    'Y sample spacing %.3f mm. Y commands at most 0.1 mm at 5 mm/s.\n' ...
                    'Includes refinement. Stopping saves results without moving back.'], ...
                    intro,from(2),[lowMm(2) highMm(2)],cfg.stepTicks(2)/cfg.ticksPerMm);
                choice = uiconfirm(ui.fig,msg,'Approve Y travel', ...
                    'Options',{'Allow Y','Stop here'},'DefaultOption',2,'CancelOption',2);
                checkStop();
                if strcmp(choice,'Allow Y')
                    verifyPosition(from);
                    yAllowed = true;
                end
                return
            end
            if strcmp(kind,'Fill recovery planes')
                remaining = prod(2*cfg.halfCounts([1 3])+1)*(1+numel(recoveryLayers(cfg)))-numel(result.p2p);
                msg = sprintf(['No supported burst on the extra Y planes. Check trigger and alignment.\n' ...
                    'Fill up to %d more XZ points in the approved box before refinement?'],remaining);
                choice = uiconfirm(ui.fig,msg,kind,'Options',{'Continue scan','Stop here'}, ...
                    'DefaultOption',2,'CancelOption',2);
                checkStop();
                if strcmp(choice,'Continue scan'), verifyPosition(from); end
                return
            end
            if strcmp(kind,'Expand search')
                msg = sprintf(['No supported burst in the first nine points.\n' ...
                    'Continue in XZ at Y %.3f mm? Y travel requires separate approval.\n' ...
                    'X %.3f to %.3f mm, Z %.3f to %.3f mm.\n' ...
                    'Up to %d more positions. Check VSX and the arrival gate first.'], ...
                    from(2),cfg.originTicks(1)/cfg.ticksPerMm+[-1 1]*span(1), ...
                    cfg.originTicks(3)/cfg.ticksPerMm+[-1 1]*span(3),prod(2*cfg.halfCounts([1 3])+1)-numel(result.p2p));
                choice = uiconfirm(ui.fig,msg,kind,'Options',{'Continue scan','Stop here'}, ...
                    'DefaultOption',2,'CancelOption',2);
                checkStop();
                if strcmp(choice,'Continue scan'), verifyPosition(from); end
                return
            end
            target = result.position_mm(result.best,:);
            if strcmp(kind,'Interior peak')
                options = {'Return + zero','Return only','Stay here'};
                reason = 'Highest supported final P2P. Both return options remeasure here. Zero resets XYZ only if the check passes.';
                if cfg.lockY, reason = ['XZ only. Y did not move. ' reason]; end
            else
                options = {'Return only','Stay here'};
                reason = 'Boundary point. Return remeasures here. Recenter before calibration. Zero is disabled.';
                if strcmp(kind,'Unconfirmed peak')
                    reason = 'The highest P2P moved on the last check. Return remeasures there. Zero is disabled.';
                end
            end
            if ~isempty(result.via_mm)
                reason = sprintf('%s\nApproach via XYZ [%.3f %.3f %.3f] mm, then Y+.',reason,result.via_mm);
            end
            msg = sprintf(['%s\n%d positions. Target #%d, %.5g %s P2P.\n\n' ...
                'XYZ now (mm)     [%+.3f  %+.3f  %+.3f]\n' ...
                'Target (mm)         [%+.3f  %+.3f  %+.3f]\n' ...
                'Move X, Y, Z (mm) [%+.3f  %+.3f  %+.3f]\n\n' ...
                'Check clearance. P2P and tone tolerance %.1f%%. Timing %.3g us.\n' ...
                'VSX is independent. Freeze there to pause. Resume for the recheck.'], ...
                reason,numel(result.p2p),result.best,result.p2p(result.best),cfg.units, ...
                from,target,target-from,cfg.repeatTolerance_pct,result.timingLimit_us);
            f.activity.Text = 'Approval needed. Use VSX Freeze to pause the transmitter.';
            showOutcome('Waiting for approval   |   No return or zero yet', ...
                sprintf('Proposed XYZ [%.3f  %.3f  %.3f] mm    |    #%d    %.4g %s P2P', ...
                target,result.best,result.p2p(result.best),cfg.units),'idle');
            stay = numel(options);
            answer = uiconfirm(ui.fig,msg,kind,'Options',options,'DefaultOption',stay,'CancelOption',stay);
            checkStop();
            if ~strcmp(answer,'Stay here')
                verifyPosition(from);
                showOutcome('Returning to target   |   Checking position and signal', ...
                    sprintf('%s    |    Target XYZ [%.3f  %.3f  %.3f] mm',answer,target),'idle');
            end
            choice = answer;
        end

        function verifyPosition(expected)
            checkStop();
            readPosition(command('P',3));
            checkStop();
            if any(~isfinite(S.pos)) || any(abs(S.pos-expected)>=0.5/cfg.ticksPerMm)
                error('xyz:changed','Stage position changed. Check coordinates before moving.');
            end
        end

        function zeroConfirmed(target)
            verifyPosition(target);
            checkStop();
            readPosition(command('ZERO',3));
            verifyPosition([0 0 0]);
            logLine(sprintf('Focus zero confirmed at scan XYZ %.3f %.3f %.3f mm.',target));
        end

        function [M,value] = acquireFocus(target,phase,index,total)
            checkStop();
            f.progress.Text = sprintf('%s  %d/%d  |  XYZ %.3f  %.3f  %.3f mm', ...
                phase,index,total,target);
            f.activity.Text = 'Positioning the stage';
            drawnow limitrate;
            checkStop();
            verifyPosition(S.pos);
            moves = focusMoves(cfg,S.pos,target,yAllowed);
            axesNames = 'XYZ';
            for leg = 1:size(moves,1)
                dim = moves(leg,1);
                expected = S.pos;
                expected(dim) = expected(dim)+moves(leg,2);
                moveBy(axesNames(dim),moves(leg,2));
                if any(~isfinite(S.pos)) || any(abs(S.pos-expected)>=0.5/cfg.ticksPerMm)
                    error('xyz:motion','Unexpected stage position. Check the coordinates.');
                end
            end
            if any(abs(S.pos-target)>=0.5/cfg.ticksPerMm)
                error('xyz:motion','Stage missed the requested coordinates.');
            end
            if strcmp(phase,'Approach'), return, end
            f.activity.Text = sprintf('Settling for %.3g s',cfg.settle_s);
            waitSeconds(cfg.settle_s);
            checkStop();
            f.activity.Text = sprintf('Recording %d shot(s)  |  Gate %.3g to %.3g us',ui.shots.Value,cfg.gate_us);
            if ismember(phase,{'Scout','Wide XZ','Track','Y recovery','Local XZ'})
                M = measure(cfg);
            else
                M = measure();
            end
            [M,value] = scoreBurst(M,cfg);
            M.focusPhase = phase;
            savePoint(pointPath(cfg,index),M);
            if strcmp(phase,'Recheck'), verifyPosition(target); end
        end
    end

    function file = pointPath(cfg,index)
        file = fullfile(cfg.folder,sprintf('%s_%04d.mat',cfg.name,index));
    end

    function checkpoint(R)
        cfg = R.settings;
        save(fullfile(cfg.folder,[cfg.name '_summary.mat']),'-struct','R','-v7','-nocompression');
    end

    function reportOutcome(R)
        % A stop during the next move can leave the stage beyond the last
        % recorded point. Only use a controller reply for the final readout.
        atEnd = [NaN NaN NaN];
        if S.positionKnown, atEnd = S.pos; end
        R = focusOutcome(R,atEnd);
        S.focus = R;
        S.resultVisible = true;
        style = 'attention';
        if R.centerConfirmed, style = 'verified'; end
        showOutcome(R.outcome,R.outcomeDetail,style);
        f = ui.focus;
        f.progress.Text = sprintf('%s  |  %d acquisitions',R.state,numel(R.p2p));
        f.activity.Text = R.note;
        f.activity.Tooltip = R.note;
        f.showBest.Text = 'View max';
        f.legend.Text = 'Star = scan max    Ring = view    x = rejected';
        i = R.highestIndex;
        if isempty(i)
            f.best.Text = 'No accepted burst in this scan';
            f.showBest.Enable = 'off';
        else
            f.best.Text = sprintf('Scan max #%d    %.5g %s P2P    |    Scan XYZ [%.3f  %.3f  %.3f] mm    |    %s', ...
                i,R.p2p(i),R.settings.units,R.position_mm(i,:),R.phase{i});
            f.showBest.Enable = 'on';
        end
        logLine(sprintf('Focus %s | %s | %s | %s | %s',R.settings.name,R.outcome, ...
            R.outcomeDetail,f.best.Text,R.note));
        checkpoint(R);
        drawField();
    end

    function updateFocus(R,M)
        S.focus = R;
        checkpoint(R);
        f = ui.focus;
        n = numel(R.p2p);
        if ~isempty(R.best)
            i = R.best;
            f.best.Text = sprintf('Pass pick #%d   %.4g %s P2P   |   Tone %.4g %s p-p   |   XYZ (mm) %.3f  %.3f  %.3f', ...
                i,R.p2p(i),R.settings.units,R.toneP2P(i),R.settings.units,R.position_mm(i,:));
            f.showBest.Enable = 'on';
        else
            f.showBest.Enable = 'off';
            f.best.Text = 'No valid candidate in this pass';
        end
        if ~strcmp(R.state,'Scanning')
            f.progress.Text = sprintf('%s  |  %d acquisitions',R.state,n);
            f.activity.Text = R.note;
        else
            f.activity.Text = sprintf('#%d  |  %s  |  %.1f dB  |  %d valid captures', ...
                n,R.quality{n},R.snr_dB(n),nnz(isfinite(R.p2p)));
        end
        f.index.Enable = 'on';
        if isempty(M) && ~isempty(R.best) && isempty(S.pending), drawField(); end
        if ~isempty(M)
            S.pending = struct('time_s',M.time_s,'voltage_V',M.voltage_V(:,end), ...
                'focusShotP2P',M.focusShotP2P);
        end
        if ~strcmp(R.state,'Scanning'), renderPending(true); end
    end

    function drawField()
        if isempty(S.focus), return, end
        R = S.focus; f = ui.focus;
        pick = displayPick(R);
        p = R.position_mm; i = f.index.Value;
        names = 'XYZ';
        % Keep the independent repeat out of the search field.
        % Display one pass at a time. The point selector can inspect previous passes.
        pass = R.passId(i);
        inPass = R.passId==pass;
        valid = inPass & isfinite(R.p2p);
        valid(R.repeat) = false;
        if any(valid)
            set(f.map,'CLim',[0 max(max(R.p2p(valid)),eps)]);
        end
        for j = 1:2
            ax = f.map(j);
            dim = j+1; hidden = 5-dim;
            mask = inPass;
            if f.slice.Value
                mask = inPass & p(:,hidden)==p(i,hidden);
                heading = sprintf('X%c   |   %c = %.3f mm (%s P2P)', ...
                    names(dim),names(hidden),p(i,hidden),R.settings.units);
            else
                heading = sprintf('X%c   |   Max over %c (%s P2P)', ...
                    names(dim),names(hidden),R.settings.units);
            end
            heading = sprintf('%s  |  %s',R.phase{i},heading);
            if ~strcmp(ax.Title.String,heading), ax.Title.String = heading; end

            % At a projected coordinate, link the color to the strongest actual shot group.
            ids = find(mask & valid);
            if ~isempty(ids)
                [~,order] = sort(R.p2p(ids),'descend');
                ids = ids(order);
                [~,first] = unique(p(ids,[1 dim]),'rows','first');
                ids = ids(first);
            end
            % Point IDs refer to immutable records in this scan. Moving
            % the selection or measuring a weaker point can leave a map unchanged.
            if isempty(ids) || ~isequal(f.field(j).UserData,ids) || ~strcmp(R.state,'Scanning') || ~valid(i)
                pad = max(0.01,0.35*R.passStep_mm(i,[1 dim]));
                xy = p(inPass,[1 dim]);
                lim = [min(xy,[],1)-pad; max(xy,[],1)+pad];
                ax.XLim = lim(:,1)'; ax.YLim = lim(:,2)';
                [S.grid(j).x,S.grid(j).y] = meshgrid(linspace(lim(1,1),lim(2,1),180), ...
                    linspace(lim(1,2),lim(2,2),140));
                set(f.field(j),'XData',ax.XLim,'YData',ax.YLim);
                x = p(ids,1); y = p(ids,dim); values = R.p2p(ids);
                set(f.points(j),'XData',x,'YData',y,'CData',values);
                if numel(x)>=3 && rank([x-x(1) y-y(1)])==2
                    field = scatteredInterpolant(x,y,values,'linear','none');
                    z = field(S.grid(j).x,S.grid(j).y);
                    set(f.field(j),'CData',z,'AlphaData',double(isfinite(z)));
                else
                    set(f.field(j),'AlphaData',zeros(2),'CData',zeros(2));
                end
                f.field(j).UserData = ids;
            end
            % A rejected shot at another depth must not cover a valid peak.
            bad = unique(p(mask & ~isfinite(R.p2p),[1 dim]),'rows');
            bad = bad(~ismember(bad,p(ids,[1 dim]),'rows'),:);
            set(f.invalid(j),'XData',bad(:,1),'YData',bad(:,2));
            if isempty(pick) || ~any(mask & all(p==p(pick,:),2))
                f.peak(j).Visible = 'off';
            else
                set(f.peak(j),'XData',p(pick,1),'YData',p(pick,dim),'Visible','on');
            end
            set(f.selected(j),'XData',p(i,1),'YData',p(i,dim));
        end
    end

    function pickPoint(layer,xy)
        % Inspect the nearest measured point, never an interpolated value.
        ids = layer.UserData;
        if isempty(ids), return, end
        ax = layer.Parent;
        dim = 2 + (layer == ui.focus.field(2));
        d = S.focus.position_mm(ids,[1 dim])-xy(1:2);
        pixelScale = ax.InnerPosition(3:4)./[diff(ax.XLim) diff(ax.YLim)];
        [~,k] = min(sum((d.*pixelScale).^2,2));
        selectPoint(ids(k));
    end

    function followPoint()
        if ui.focus.follow.Value && ~isempty(S.focus)
            selectPoint(numel(S.focus.p2p));
            ui.focus.follow.Value = true;
        end
    end

    function selectPeak()
        if isempty(S.focus), return, end
        pick = displayPick(S.focus);
        if ~isempty(pick), selectPoint(pick); end
    end

    function i = displayPick(R)
        i = R.best;
        if isfield(R,'highestIndex'), i = R.highestIndex; end
    end

    function selectPoint(i)
        if isempty(S.focus), return, end
        i = min(i,numel(S.focus.p2p));
        f = ui.focus;
        f.follow.Value = false;
        f.index.Value = i;
        drawField();
        try
            M = load(pointPath(S.focus.settings,i),'time_s','voltage_V','focusShotP2P');
            showTrace(i,M);
        catch err
            set(f.signal,'XData',NaN,'YData',NaN);
            f.info.Text = sprintf('Cannot read point #%d. %s',i,err.message);
            warning('xyz:trace','%s',err.message);
        end
    end

    function showTrace(i,M)
        f = ui.focus;
        R = S.focus; cfg = R.settings;
        f.info.Text = sprintf('#%d   XYZ [%.3f  %.3f  %.3f] mm    |    Burst P2P %.4g %s    |    Last shot %.4g %s', ...
            i,R.position_mm(i,:),R.p2p(i),cfg.units,M.focusShotP2P(end),cfg.units);
        if ~isfinite(R.p2p(i))
            f.info.Text = sprintf('#%d   %s   |   %.1f dB   |   Excluded from search',i,R.quality{i},R.snr_dB(i));
        end
        set(f.signal,'XData',M.time_s*1e6,'YData',M.voltage_V(:,end)*cfg.scale);
        f.lo.Value = cfg.gate_us(1); f.hi.Value = cfg.gate_us(2);
        f.lo.Visible = 'on'; f.hi.Visible = 'on';
    end

%% Shutdown
    function onClose()
        S.closing = true;
        if S.busy
            requestStop();          % runSafely closes the window after the job stops.
        else
            shutdown();
        end
    end

    function shutdown()
        closeLog();
        closeScope();
        S.stage = [];
        delete(ui.fig);
    end
end

function E = loadPicoEnums()
% Run the PS5000aConfig script in its own workspace.
ps5000aEnuminfo = [];
PS5000aConfig;
E = ps5000aEnuminfo;
end

function requireOK(status, operation)
if status ~= PicoStatus.PICO_OK
    error('xyz:scope', '%s failed with Pico status %d.', operation, status);
end
end

function [level, edges] = triggerEdges(b, edge, lo, hi)
% Use the pulse midpoint only when the selected edge actually crosses it.
level = min(max((hi + lo)/2, 0.02), 4.9);
edges = [];
if hi - lo <= 0.3 || level <= lo || level >= hi, return, end
if strcmp(edge, 'Rising')
    before = b < level;
    active = b >= level;
else
    before = b > level;
    active = b <= level;
end
edges = find(before(1:end-1) & active(2:end)) + 1;
end

function [f, amp] = displaySpectrum(v, dt, band)
% Reuse the Hann window and display bins across equal-length captures.
persistent key w normFactor nfft bins freq
N = numel(v);
if ~isequal(key, [N dt band])
    w = 0.5 * (1 - cos(2*pi*(0:N-1)'/(N-1)));
    normFactor = sum(w);
    nfft = 2^nextpow2(4*N);
    allFreq = (0:nfft/2)' / (nfft*dt) / 1e6;
    bins = find(allFreq >= band(1) & allFreq <= band(2));
    freq = allFreq(bins);
    key = [N dt band];
end
Y = fft((v - mean(v)).*w, nfft);
amp = abs(Y(bins)) / normFactor;
interior = bins > 1 & bins < nfft/2+1;
amp(interior) = 2 * amp(interior);
f = freq;
end

function savePoint(path, M)
% Write full precision without spending acquisition time on compression.
format = '-v7';
if numel(M.voltage_V) * 8 >= 2^31 - 1024, format = '-v7.3'; end
save(path, '-struct', 'M', format, '-nocompression');
end

function [M,value] = scoreBurst(M,cfg)
% Coherent amplitude over 12 cycles. Compare to equal-duration windows
% outside the arrival gate. No Signal Processing Toolbox required.
t = M.time_s(:)*1e6;
dt = t(2)-t(1);
L = round(12/(dt*cfg.tone_MHz));
idx = find(t>=cfg.gate_us(1) & t<cfg.gate_us(2));
assert(numel(idx)>=L && L>=24,'Check the tone, sample interval and arrival gate.');
% Sample the background at nonoverlapping intervals on either side.
bg = [1:L:idx(1)-L, idx(end)+1:L:numel(t)-L+1];
assert(numel(bg)>=3,'Leave at least three full background windows outside the gate.');
n = size(M.voltage_V,2);
M.focusShotP2P = nan(1,n);
M.burstSNR_dB = nan(1,n);
M.maxSNR_dB = nan(1,n);
M.toneFraction = nan(1,n);
M.acceptedShots = false(1,n);
M.burstTime_us = NaN;
M.focusGate_us = cfg.gate_us;
M.focusUnits = cfg.units;
M.focusP2P = NaN;
M.toneP2P = NaN;
value = NaN;
if M.clipped || any(~isfinite(M.voltage_V(:)))
    M.signalStatus = 'Clipped or invalid waveform';
    return
end
osc = exp(-2i*pi*cfg.tone_MHz*t);
starts = idx(1):idx(end)-L+1;
amp = zeros(numel(starts),n);
floorV = zeros(1,n);
for k = 1:n
    x = M.voltage_V(:,k);
    x = x-mean(x);
    z = [0; cumsum(x.*osc)];
    amp(:,k) = 2*abs(z(starts+L)-z(starts))/L;
    background = 2*abs(z(bg+L)-z(bg))/L;
    % Post-FUS imaging pulses and echoes may contaminate a few windows.
    % A Rayleigh median estimates RMS for narrowband Gaussian background.
    floorV(k) = sqrt(mean(background.^2));
    if numel(background)>=12
        floorV(k) = max(median(background)/sqrt(log(2)),0.25*floorV(k));
    end
    floorV(k) = max(floorV(k),eps);
end
% Find one shared arrival window. An isolated large sample must not win.
M.maxSNR_dB = 20*log10(max(max(amp,[],1),eps)./floorV);
[~,at] = max(median(amp./floorV,2));
win = starts(at)+(0:L-1);
segment = M.voltage_V(win,:);
segment = segment-mean(segment,1);
M.burstSNR_dB = 20*log10(max(amp(at,:),eps)./floorV);
M.toneFraction = amp(at,:).^2./max(2*mean(segment.^2,1),eps^2);
M.focusShotP2P = (max(segment,[],1)-min(segment,[],1))*cfg.scale;
% A narrow tone must account for a substantial fraction of the energy.
% Also reject impulses superimposed on a tone and unstable shot amplitudes.
ok = M.burstSNR_dB>=cfg.minSNR_dB & M.toneFraction>=0.25 & ...
    max(abs(segment),[],1)<=5*sqrt(mean(segment.^2,1));
if any(ok)
    level = median(amp(at,ok));
    ok = ok & abs(amp(at,:)-level)<=0.30*level;
end
M.acceptedShots = ok;
if nnz(ok)<max(2,floor(n/2)+1)
    M.signalStatus = 'No repeatable burst';
    return
end
% Use the center of energy of the coherent pulse for repeat timing.
% The maximum 12-cycle window can slide inside a longer flat burst.
M.windowCenter_us = mean(t(win));
power = median(amp(:,ok).^2,2);
power = max(power-0.10*max(power),0);
centers = t(starts)+(L-1)*dt/2;
M.burstTime_us = sum(centers(:).*power)/sum(power);
M.signalStatus = 'Burst detected';
value = median(M.focusShotP2P(ok));
M.focusP2P = value;
M.toneP2P = 2*median(amp(at,ok))*cfg.scale;
end

function R = focusOutcome(R,atEnd)
% Keep the scan maximum, the approved target, and the controller readout
% separate. The independent recheck cannot become a new search candidate.
values = R.p2p;
values(R.repeat) = NaN;
R.highestIndex = [];
if any(isfinite(values))
    [~,R.highestIndex] = max(values,[],'omitnan');
end
R.endPosition_mm = atEnd;
R.centerConfirmed = false;
known = all(isfinite(atEnd));
if known
    detail = sprintf('Stage XYZ [%.3f  %.3f  %.3f] mm',atEnd);
else
    detail = 'Stage position unknown';
end
zero = 'NOT ZEROED';
if R.zeroConfirmed
    zero = 'XYZ ZEROED';
elseif ~isempty(R.zeroAt_mm)
    zero = 'ZERO UNCONFIRMED';
end
if ~isempty(R.returnedTo_mm)
    target = R.position_mm(R.best,:);
    expected = target;
    if R.zeroConfirmed, expected = [0 0 0]; end
    R.centerConfirmed = R.returnVerified && strcmp(R.kind,'Interior peak') && ...
        ismember(R.state,{'At peak','At XZ peak'}) && known && ...
        all(abs(atEnd-expected)<0.5/R.settings.ticksPerMm) && ...
        all(abs(R.returnedTo_mm-target)<0.5/R.settings.ticksPerMm);
    detail = sprintf('%s    |    Target #%d in scan XYZ [%.3f  %.3f  %.3f] mm',detail,R.best,target);
    if R.centerConfirmed
        status = 'CENTERED AT FINAL PEAK';
        if R.settings.lockY, status = 'CENTERED IN XZ ONLY'; end
        detail = sprintf('%s    |    Recheck %.4g %s',detail,R.p2p(R.repeat),R.settings.units);
    else
        status = 'RETURNED   |   FOCUS UNVERIFIED';
    end
elseif ismember(R.decision,{'Return + zero','Return only'})
    status = 'RETURN INCOMPLETE';
elseif strcmp(R.decision,'Stay here')
    status = 'STAYED HERE   |   NO RETURN';
else
    status = 'NO RETURN';
    if isempty(R.highestIndex)
        detail = [detail '    |    No accepted burst'];
    else
        detail = [detail '    |    Focus unverified'];
    end
end
R.outcome = [status '   |   ' zero];
if ~R.centerConfirmed, R.outcome = [R.outcome '   |   ' R.state]; end
R.outcomeDetail = detail;
end

function [lo,hi] = scanBounds(cfg)
% Immutable origin, even when a pass is recentered on a new measurement.
span = cfg.halfCounts.*cfg.stepTicks;
lo = cfg.originTicks-span;
lo(2) = lo(2)-cfg.extraY*cfg.stepTicks(2);
hi = cfg.originTicks+span;
assert(cfg.extraY>=0 && cfg.extraY<=20 && cfg.extraY==fix(cfg.extraY) && ...
    span(2)<=3*cfg.ticksPerMm && all(lo<=cfg.originTicks & hi>=cfg.originTicks), ...
    'Invalid travel bounds. Positive Y cannot exceed start + 3 mm.');
end

function layers = recoveryLayers(cfg)
% Search the away side first. Keep the same clearance on the positive side.
n = cfg.halfCounts(2);
away = n+cfg.extraY;
layers = [-unique([ceil(away/2) away]) unique([ceil(n/2) n])];
layers(layers==0) = [];
end

function [spacing,offsets] = finalGrid(cfg)
% Express every target as an integer controller tick. On this stage
% 0.050 mm is 25 ticks. Never coarsen a finer custom setting.
spacing = round(cfg.stepTicks/2^cfg.refinements);
if cfg.lockY, spacing(2) = 0; end
offsets = zeros(0,3);
if cfg.refinements==0, return, end
spacing = min(spacing,round(0.050*cfg.ticksPerMm));
% Snake through XZ first, advancing Y only between planes.
offsets = snakeGrid([1 1 double(~cfg.lockY)]);
offsets = offsets(:,[1 3 2]);
end

function count = scanBudget(cfg)
planeSize = prod(2*cfg.halfCounts([1 3])+1);
[~,finalOffsets] = finalGrid(cfg);
count = planeSize + size(finalOffsets,1) + 1 + 2*(5 + 2*~cfg.lockY); % grid, return and up to two checks
if cfg.lockY
    count = count + 9*cfg.refinements;
else
    count = count + 2*cfg.halfCounts(2)+cfg.extraY+1;
    if cfg.refinements>0
        count = count + 9 + 11 + 7*(cfg.refinements-1);
    end
    if cfg.wide, count = count + planeSize*numel(recoveryLayers(cfg)); end
end
end

function moves = focusMoves(cfg,from,target,yAllowed)
% Last check before dispatch, including the return and recheck.
scale = cfg.ticksPerMm;
ends = [from;target]*scale;
assert(all(isfinite(ends(:))) && all(abs(ends(:)-round(ends(:)))<1e-5), ...
    'Invalid stage coordinates.');
ends = round(ends);
[lo,hi] = scanBounds(cfg);
assert(all(all(ends>=lo & ends<=hi)),'Motion outside approved scan limits.');
if cfg.lockY || ~yAllowed
    assert(all(ends(:,2)==cfg.originTicks(2)),'Y is locked.');
end
delta = ends(2,:)-ends(1,:);
moves = zeros(0,2);
for axisIndex = [1 3 2]
    remaining = delta(axisIndex);
    while remaining~=0
        ticks = remaining;
        if axisIndex==2
            assert(yAllowed && ~cfg.lockY && cfg.stepTicks(2)>0 && cfg.stepTicks(2)<=0.5*scale, ...
                'Y movement disabled or step too large.');
            ticks = sign(remaining)*min([abs(remaining) cfg.stepTicks(2) floor(0.1*scale)]);
        end
        moves(end+1,:) = [axisIndex ticks/scale]; %#ok<AGROW>
        remaining = remaining-ticks;
    end
end
end

function R = focusSearch(cfg,acquire,update,ask,zero)
% All targets, bounds and duplicate checks use integer controller ticks.
step = cfg.stepTicks;
radius = cfg.halfCounts;
radius(2) = 0;
center = cfg.originTicks;
[lo,hi] = scanBounds(cfg);
visited = zeros(0,3);
R.settings = cfg;
[finalTicks,finalOffsets] = finalGrid(cfg);
R.settings.finalStep_mm = finalTicks/cfg.ticksPerMm;
R.total = scanBudget(cfg);
assert(cfg.lockY==(lo(2)==hi(2)),'Invalid Y limits.');
neighbours = snakeGrid([1 0 1]);
R.yApproved = false;
R.xzBest = [];
R.position_mm = zeros(0,3);
R.toneP2P = zeros(0,1);
R.p2p = zeros(0,1);
R.hasNeighbour = false(0,1);
R.snr_dB = zeros(0,1);
R.arrival_us = zeros(0,1);
R.quality = cell(0,1);
R.phase = cell(0,1);
R.best = [];
R.repeat = [];
R.state = 'Scanning';
R.note = '';
R.deviation_pct = NaN;
R.toneDeviation_pct = NaN;
R.decision = '';
R.kind = '';
R.zeroAt_mm = [];
R.via_mm = [];
R.returnedTo_mm = [];
R.returnVerified = false;
R.timingLimit_us = min(0.25,1/cfg.tone_MHz);
R.yTravel_mm = [NaN NaN]; % commanded distance and estimated acoustic path change
R.yWarning = '';
R.yReturnShift_us = NaN;
R.zeroConfirmed = false;
R.gridComplete = false;
R.expansion = '';
R.passId = zeros(0,1);
R.passStep_mm = zeros(0,3);
R.passWinners = [];
R.shotCount = zeros(0,1);
passStart = 1;
passNumber = 1;
passStep = step;
if cfg.wide
    % Probe the closest nine XZ positions first, starting at the current
    % position. Expand only inside the box shown at initial approval.
    core = snakeGrid([1 0 1]);
    core = [0 0 0; core(any(core,2),:)];
    if ~visit(center+core.*step,'Scout'), return, end
    if ~supported() && prod(2*radius+1)>9
        R.expansion = ask(R,'Expand search');
        update(R,[]);
        if ~strcmp(R.expansion,'Continue scan')
            finish('Scout stopped','Expansion declined. No return or zero.');
            return
        end
    end
    % Distribute a first set of probes across the whole approved XZ plane.
    % Fill the remaining lattice if those probes do not locate a burst.
    sparseGrid = snakeGrid(floor(radius/2))*2;
    if cfg.early && ~supported()
        if ~probePlane(center,'Wide XZ'), return, end
    end
    for ring = 2:max(radius)
        if cfg.early && supported() && hasContrast(), break, end
        plane = perimeter(min(radius,ring));
        if ~visit(center+plane.*step,'Wide XZ'), return, end
    end
    R.gridComplete = size(visited,1)==prod(2*radius+1); % initial XZ plane
    if ~supported() && ~cfg.lockY
        R.yApproved = strcmp(ask(R,'Y recovery'),'Allow Y');
        if ~R.yApproved
            finish('No focus','No supported burst in XZ. Y recovery declined. No return or zero.');
            return
        end
        update(R,[]);
        layers = recoveryLayers(cfg);
        if cfg.early
            % Try dispersed XZ samples on each allowed layer before filling
            % an entire empty plane. Confirm a hit with adjacent samples.
            for yOffset = layers
                section = center+[0 yOffset 0].*step;
                if ~probePlane(section,'Y recovery'), return, end
                if supported(), break, end
            end
            if ~supported() && ~strcmp(ask(R,'Fill recovery planes'),'Continue scan')
                finish('No focus','Sparse Y recovery found no supported burst. No return or zero.');
                return
            end
        end
        for yOffset = layers
            if supported(), break, end
            for ring = 1:max(radius)
                plane = perimeter(min(radius,ring));
                if ring==1, plane = [0 0 0; plane]; end %#ok<AGROW>
                plane(:,2) = yOffset;
                if ~visit(center+plane.*step,'Y recovery'), return, end
                if cfg.early && supported() && hasContrast(), break, end
            end
            if supported(), break, end
        end
    end
    if ~supported()
        finish('No focus','No supported burst in this box. Check trigger, gate and alignment. No zero.');
        return
    end
    % Climb on the coarse lattice until every in-bounds neighbour has
    % been checked. Strict improvement and the finite lattice bound this loop.
    while true
        anchor = visited(R.best,:);
        probes = [neighbours; -2 0 0; 2 0 0; 0 0 -2; 0 0 2];
        % Probe the opposite side as well as the local shoulders.
        mirror = center+(anchor-center).*[-1 1 -1];
        probes = unique([anchor+probes.*step; mirror; mirror(1) anchor(2:3); anchor(1:2) mirror(3)],'rows','stable');
        % Check a separated rival before treating a single high sample as a lobe.
        if ~visit(probes,'Track'), return, end
        rival = find(~R.hasNeighbour & R.toneP2P>=0.95*R.toneP2P(R.best));
        for k = rival'
            if ~visit(visited(k,:)+neighbours.*step,'Track'), return, end
        end
        if isequal(anchor,visited(R.best,:)), break, end
    end
else
    if ~visit(center+snakeGrid(radius).*step,'Local XZ'), return, end
    R.gridComplete = true;
end
% Coarse search is the only pass that shares measurements across rings.
if ~qualified('Coarse XZ',true), return, end
far = any(abs(visited(:,[1 3])-visited(R.best,[1 3]))>step([1 3]),2);
if any(far & R.hasNeighbour & R.toneP2P>=0.95*R.toneP2P(R.best))
    finish('Competing peaks','Separated regions within 5%. Inspect the XZ map. No zero.');
    return
end
xzPasses = cfg.refinements;
if ~cfg.lockY, xzPasses = min(xzPasses,1); end
for level = 1:xzPasses
    anchor = visited(R.best,:);
    spacing = round(step/2^level);
    label = sprintf('Fine XZ %d',level);
    if ~fresh(anchor+neighbours.*spacing,label,spacing), return, end
end
R.xzBest = R.best;
if ~cfg.lockY
    if ~R.yApproved
        R.yApproved = strcmp(ask(R,'Search Y'),'Allow Y');
        if ~R.yApproved
            finish('XZ only','Y scan declined. XZ candidate saved. No return or zero.');
            return
        end
        update(R,[]);
    end
    % Include the starting Y again, even if sampled earlier in XZ.
    sweep = (lo(2):step(2):hi(2))';
    lineTargets = repmat(visited(R.best,:),numel(sweep),1);
    lineTargets(:,2) = sweep;
    if ~fresh(lineTargets,'Coarse Y',step), return, end
    % Save the timing change at the common coordinate for diagnostics.
    same = find(R.passId==passNumber & all(visited==visited(R.xzBest,:),2),1);
    if ~isempty(same), R.yReturnShift_us = R.arrival_us(same)-R.arrival_us(R.xzBest); end
    % Timing is an independent diagnostic, never used to correct motion.
    line = find(R.passId==passNumber & isfinite(R.arrival_us));
    dy = diff(R.position_mm(line([1 end]),2));
    % Long-baseline pairwise slopes reduce the effect of weak endpoints.
    y = R.position_mm(line,2);
    sep = y-y';
    dt = R.arrival_us(line)-R.arrival_us(line)';
    use = sep>=dy/2;
    path = dy*median(-1.48*dt(use)./sep(use));
    R.yTravel_mm = [dy path];
    if dy>=1 && abs(path-dy)>max(0.25,0.15*dy)
        R.yWarning = sprintf('Y %.2f mm vs acoustic path %.2f mm. Check Y travel. No zero.',dy,path);
        finish('Check Y travel',R.yWarning);
        return
    end
    if max(R.toneP2P(line))<1.03*min(R.toneP2P(line)) && numel(line)==numel(sweep)
        finish('Y unresolved','Y response is flat within 3%. XZ saved. No zero.');
        return
    end
    for level = 1:cfg.refinements
        anchor = visited(R.best,:);
        spacing = round(step/2^level);
        if level==1
            % Recenter the full XZ patch after Y travel. Check Y on both
            % sides, without duplicating the whole patch at each end.
            offsets = [0 -1 0; neighbours; 0 1 0];
        else
            % A fresh center and both neighbours on each axis.
            offsets = [0 -1 0; -1 0 0; 0 0 -1; 0 0 0; 1 0 0; 0 0 1; 0 1 0];
        end
        label = sprintf('Fine XYZ %d',level);
        if ~fresh(anchor+offsets.*spacing,label,spacing), return, end
    end
end
% Keep the original approach passes for coverage. Sample all combinations
% of neighbouring offsets so the peak can shift along several axes at once.
if ~isempty(finalOffsets)
    targets = visited(R.best,:)+finalOffsets.*finalTicks;
    if any(any(targets<lo | targets>hi))
        complete('Boundary peak',ask(R,'Boundary peak'));
        return
    end
    label = 'Final XYZ';
    if cfg.lockY, label = 'Final XZ'; end
    if ~fresh(targets,label,finalTicks), return, end
end
% Bracket the latest winner, including when it was on a local grid edge.
% Measure the center from the negative Y side, then use the same approach
% after approval. Do not promote a wandering maximum to a verified peak.
peak = [];
if ~isempty(finalOffsets), peak = R.best; end
kind = 'Interior peak';
for attempt = 1:2
    previous = R.best;
    anchor = visited(R.best,:);
    spacing = finalTicks;
    offsets = [0 -1 0; 0 0 0; -1 0 0; 1 0 0; 0 0 -1; 0 0 1; 0 1 0];
    if cfg.lockY, offsets = offsets(offsets(:,2)==0,:); end
    targets = anchor+offsets.*spacing;
    if any(any(targets<lo | targets>hi))
        complete('Boundary peak',ask(R,'Boundary peak'));
        return
    end
    passStart = numel(R.toneP2P)+1;
    passNumber = passNumber+1;
    passStep = spacing;
    R.best = [];
    if ~visit(targets,'Bracket'), return, end
    if ~stableCenter(previous), return, end
    mid = passStart+double(~cfg.lockY);
    values = R.toneP2P(passStart:end);
    if any(~isfinite(values)) || max(values)-min(values)<=eps(max(values)) || ...
            any(~isfinite(R.arrival_us(passStart:end))) || ...
            any(abs(R.arrival_us(passStart:end)-R.arrival_us(mid))> ...
            R.timingLimit_us+max(spacing)/cfg.ticksPerMm/1.48)
        finish('Unresolved','Missing or inconsistent neighbours. No zero.');
        return
    end
    % Keep the strongest supported reading across the final grid and
    % both checks. An equal reading should not displace the incumbent.
    if isempty(peak) || R.p2p(R.best)>R.p2p(peak), peak = R.best; end
    R.best = peak;
    centered = isequal(visited(peak,:),anchor);
    if centered
        R.passWinners(passNumber) = mid;
    else
        R.passWinners(passNumber) = peak;
        if attempt==1, continue, end
        kind = 'Unconfirmed peak';
    end
    if max(values)>R.toneP2P(mid)*1.03
        finish('Unresolved','Peak still rising or tone and P2P disagree. No zero.');
        return
    end
    if max(R.p2p(passStart:end))>R.p2p(mid)*1.10
        finish('P2P disagreement','A neighbour exceeds the center by over 10% P2P. No zero.');
        return
    end
    if centered
        break
    end
end
if ~cfg.lockY && strcmp(kind,'Interior peak')
    R.via_mm = R.position_mm(passStart,:);
end
update(R,[]);
complete(kind,ask(R,kind));

    function ok = fresh(targets,phase,spacingTicks)
        previous = R.best;
        passStart = numel(R.toneP2P)+1;
        passNumber = passNumber+1;
        passStep = spacingTicks;
        R.best = [];
        ok = visit(targets,phase) && stableCenter(previous) && qualified(phase,false);
    end

    function ok = stableCenter(previous)
        % A repeat after a persistent slip can agree with itself. Compare
        % the new anchor to earlier readings at the same controller ticks.
        same = find(all(visited==visited(previous,:),2));
        current = same(end);
        old = same(same<current & isfinite(R.toneP2P(same)));
        ok = ~isempty(old) && current>=passStart && isfinite(R.toneP2P(current)) && ...
            all(abs(R.arrival_us(old)-R.arrival_us(current))<=R.timingLimit_us) && ...
            R.toneP2P(current)>=max(R.toneP2P(old))*(1-min(10,cfg.repeatTolerance_pct)/100);
        if ~ok
            reason = 'No valid repeat at the same XYZ. Check travel.';
            if ~isempty(old) && current>=passStart && isfinite(R.toneP2P(current))
                reason = sprintf('Same XYZ, #%d to #%d. P2P %.4g to %.4g %s. Tone %+.1f%%, arrival %+.3f us.', ...
                    previous,current,R.p2p(previous),R.p2p(current),cfg.units, ...
                    100*(R.toneP2P(current)/R.toneP2P(previous)-1),R.arrival_us(current)-R.arrival_us(previous));
            end
            finish('Center shifted',reason);
        end
    end

    function ok = qualified(phase,needContrast)
        ok = false;
        if isempty(R.best)
            finish('No signal',[phase ' has no repeatable pulse. No return or zero.']);
            return
        end
        if ~supported() || all(R.toneP2P(passStart:end)==R.toneP2P(R.best))
            finish('Unresolved',[phase ' lacks a distinct supported peak. No return or zero.']);
            return
        end
        if needContrast && ~hasContrast()
            finish('Low contrast','No distinct XZ peak. No return or zero.');
            return
        end
        R.passWinners(passNumber) = R.best;
        update(R,[]);
        point = visited(R.best,:);
        edge = (point==lo | point==hi) & hi>lo;
        if startsWith(phase,'Coarse XZ') || startsWith(phase,'Fine XZ')
            edge(2) = false; % recovery at a Y boundary still needs the Y sweep
        end
        if any(edge)
            complete('Boundary peak',ask(R,'Boundary peak'));
            return
        end
        ok = true;
    end

    function ok = probePlane(origin,phase)
        % Probe around this hit immediately, even when an isolated, larger
        % sample was recorded on a different layer.
        ok = false;
        for q = 1:size(sparseGrid,1)
            point = origin+sparseGrid(q,:).*step;
            if ismember(point,visited,'rows'), continue, end
            if ~visit(point,phase), return, end
            if isfinite(R.toneP2P(end))
                if ~visit(point+neighbours.*step,'Track'), return, end
                if supported() && hasContrast(), break, end
            end
        end
        ok = true;
    end

    function ok = visit(targets,phase)
        targets = targets(all(targets>=lo & targets<=hi,2),:);
        targets = targets(~ismember(targets,visited(passStart:end,:),'rows'),:);
        ok = false;
        for row = 1:size(targets,1)
            sample(targets(row,:),phase,false);
            if ~strcmp(R.state,'Scanning'), return, end
            if cfg.early && ismember(phase,{'Wide XZ','Y recovery'}) && supported() && hasContrast()
                break
            end
        end
        ok = true;
    end

    function yes = hasContrast()
        good = R.toneP2P(R.hasNeighbour & R.passId==passNumber);
        good = good(isfinite(good));
        yes = numel(good)>1 && max(good)>=cfg.edgeRatio*min(good);
    end

    function yes = supported()
        yes = ~isempty(R.best) && R.hasNeighbour(R.best);
    end

    function complete(kind,decision)
        R.kind = kind;
        R.decision = decision;
        if ~ismember(decision,{'Return + zero','Return only'})
            finish(kind,'Stayed at the last point. No return, recheck or zero.');
            return
        end
        assert(strcmp(kind,'Interior peak') || strcmp(decision,'Return only'),'Cannot zero an unverified peak.');
        target = R.position_mm(R.best,:);
        update(R,[]);
        if ~isempty(R.via_mm)
            acquire(R.via_mm,'Approach',numel(R.p2p)+1,R.total);
        end
        sample(visited(R.best,:),'Recheck',true);
        R.returnedTo_mm = R.position_mm(end,:);
        if ~strcmp(R.state,'Scanning'), return, end
        if R.deviation_pct>cfg.repeatTolerance_pct || R.toneDeviation_pct>cfg.repeatTolerance_pct || abs(R.arrival_us(end)-R.arrival_us(R.best))>R.timingLimit_us
            finish('Repeat mismatch',sprintf('P2P %.2f%%, tone %.2f%% (limit %.1f%%), time %.2f us (limit %.3g us). No zero.', ...
                    R.deviation_pct,R.toneDeviation_pct,cfg.repeatTolerance_pct,abs(R.arrival_us(end)-R.arrival_us(R.best)),R.timingLimit_us));
            return
        end
        % The last bracket and the return may each drift a little in
        % the same direction. Also compare the return to earlier passes.
        if strcmp(kind,'Interior peak') && ~stableCenter(R.best), return, end
        R.returnVerified = true;
        action = 'Origin unchanged.';
        if strcmp(decision,'Return + zero')
            R.zeroAt_mm = target;
            update(R,[]);
            zero(target);
            R.zeroConfirmed = true;
            action = 'XYZ zeroed. Maps use scan coordinates.';
        end
        if strcmp(kind,'Interior peak')
            if cfg.lockY
                finish('At XZ peak',sprintf('Returned. P2P change %.2f%%. Y fixed. %s',R.deviation_pct,action));
            else
                finish('At peak',sprintf('Returned to peak. P2P change %.2f%%. %s',R.deviation_pct,action));
            end
        elseif strcmp(kind,'Unconfirmed peak')
            finish(kind,'Returned to the strongest reading. Repeat passed but peak location is unconfirmed. No zero.');
        else
            finish('At edge','Edge verified. Original zero kept. Recenter before calibration.');
        end
    end

    function sample(target,label,isRepeat)
        assert(R.yApproved || target(2)==center(2),'No Y permission.');
        assert(all(target>=lo & target<=hi),'Planned position outside the approved box.');
        index = numel(R.p2p)+1;
        assert(index<=R.total,'Scan exceeded approved position count.');
        [M,value] = acquire(target/cfg.ticksPerMm,label,index,R.total);
        assert(all(abs(M.position_mm*cfg.ticksPerMm-target)<0.5),'Position differs from requested coordinates.');
        visited(index,:) = target;
        R.position_mm(index,:) = M.position_mm;
        R.phase{index,1} = label;
        R.passId(index,1) = passNumber;
        R.passStep_mm(index,:) = passStep/cfg.ticksPerMm;
        R.shotCount(index,1) = numel(M.burstSNR_dB);
        R.p2p(index,1) = value;
        R.toneP2P(index,1) = M.toneP2P;
        R.hasNeighbour(index,1) = false;
        R.snr_dB(index,1) = median(M.burstSNR_dB);
        R.arrival_us(index,1) = M.burstTime_us;
        R.quality{index,1} = M.signalStatus;
        if isRepeat, R.repeat = index; end
        if M.clipped || strcmp(M.signalStatus,'Clipped or invalid waveform')
            R.p2p(index) = NaN;
            R.toneP2P(index) = NaN;
            R.state = 'Invalid capture';
            R.note = 'Check CH A range and signal. Search stopped. No zero.';
        elseif isRepeat
            if ~isfinite(value)
                R.state = 'Signal lost';
                R.note = 'No matching burst on recheck. No zero.';
            else
                R.deviation_pct = 100*abs(value/R.p2p(R.best)-1);
                R.toneDeviation_pct = 100*abs(M.toneP2P/R.toneP2P(R.best)-1);
            end
        elseif isfinite(value)
            % Isolated shots may seed a local probe but cannot outrank a
            % supported cluster or certify a pass by themselves.
            ids = (passStart:index-1)';
            near = isfinite(R.p2p(ids)) & all(abs(visited(ids,:)-target)<=passStep,2) & ...
                abs(R.arrival_us(ids)-M.burstTime_us)<=2+norm(passStep/cfg.ticksPerMm)/1.48;
            R.hasNeighbour(ids(near)) = true;
            R.hasNeighbour(index) = any(near);
            ids = (passStart:index)';
            if any(R.hasNeighbour(ids)), ids = ids(R.hasNeighbour(ids)); end
            if startsWith(label,'Final ') || strcmp(label,'Bracket')
                [~,win] = max(R.p2p(ids));
            else
                [~,win] = max(R.toneP2P(ids));
            end
            R.best = ids(win);
        end
        update(R,M);
    end

    function finish(state,note)
        R.state = state;
        R.note = note;
        update(R,[]);
    end
end


function points = perimeter(r)
% Walk a whole perimeter without crossing through the already sampled box.
x = r(1); z = r(3);
a = (-x:x-1)'; b = (-z:z-1)';
points = [a zeros(2*x,1) -z*ones(2*x,1); ...
          x*ones(2*z,1) zeros(2*z,1) b; ...
          -a zeros(2*x,1) z*ones(2*x,1); ...
          -x*ones(2*z,1) zeros(2*z,1) -b];
end

function offsets = snakeGrid(radius)
% Reverse successive rows and planes to avoid traversing the box to reset.
x = (-radius(1):radius(1))';
y = -radius(2):radius(2);
z = -radius(3):radius(3);
plane = zeros(numel(x)*numel(y),3);
for row = 1:numel(y)
    idx = (row-1)*numel(x)+(1:numel(x));
    plane(idx,1) = x;
    plane(idx,2) = y(row);
    x = flipud(x);
end
offsets = zeros(prod(2*radius+1),3);
for layer = 1:numel(z)
    idx = (layer-1)*size(plane,1)+(1:size(plane,1));
    offsets(idx,:) = plane;
    offsets(idx,3) = z(layer);
    plane = flipud(plane);
end
end
