%scanner control code

%clear remaining variable values in the working space
%start a stopwatch
clear all;
tic

% scan constants------------------------------------------------------------
% the code is for a 3d scanning, with X, Y and Z axis being variables
%------------the length is in unit of (m)------------

	% number of steps the scanner takes per meter
    steps_per_meter = 200000; %the motor use a 5 micron step, so takes 200000 steps to finish 1m travel
    
	% scan dimensions in meters
    X_scan_dist = 0.6; 

	% steps per move
    X_step = 200; %5 micron for one step, 200 steps for 1mm travel

	% spatial resolution (travel distance) of each move in meter
    X_move_resolution = X_step/steps_per_meter; 

	% total number of moves
    X_n = round(X_scan_dist*steps_per_meter/X_step);

	% steps taken per second
    X_speed = 2000; %default speed by Velmax official document is 2000 steps per second

	% The Y and Z parameters will be the same in meaning as X's
	% Y parameters
    Y_scan_dist = 0.6; 
    Y_step = 200; %5 micron for one step, 200 steps for 1mm travel
    Y_move_resolution = Y_step/steps_per_meter; 
    Y_n = round(Y_scan_dist*steps_per_meter/Y_step); 
    Y_speed = 2000; 

	% Z parameters
    Z_scan_dist = 0.6;
    Z_step = 200; %5 micron for one step, 200 steps for 1mm travel
    Z_move_resolution = Z_step/steps_per_meter;
    Z_n = round(Z_scan_dist*steps_per_meter/Z_step);
    Z_speed = 2000;

	% Break time to take each measurement and allow stablizing
    time_break_measure = 1; 

	% tbd
	% I don't know what this value is intended for, but seems it is currently used only after the first scan
	% Maybe this is unnecessary in our future code
    time_break_tbd = 1.5; 

	% break after each full scan is completed, and allow the scanner to return to origin
    time_break_reset = 60; 
    
    % move testing------
    % Y_n = 5;
    % X_n = 5;
    
	% Total number
    Ntot=X_n*Y_n*Z_n; 

%connect to lock-in amp and scanner----------------------------------------
    %Open GPIB Lock-in (if address change enter command "tmtool" and scan GPIB) 
        g=gpib('ni',0,8);
        fopen(g)
        fprintf(g,'*IDN?')
        fscanf(g)

    % Open Serial Translation stage VXM
        vxm=serial('COM3','BaudRate',9600,'DataBits',8,'Parity','None','StopBits',1);
        fopen(vxm)
        % fprintf(vxm,'F,C,I2M200,I1M200,I2M-200,I1M-200,R')
        % fprintf(vxm,'F,C,S3M3810,R')
        % fprintf(vxm,'F,C,I1M-12600,R')
        fprintf(vxm,['F,C,SA1M',num2str(X_speed)]);
        fprintf(vxm,['F,C,S2M',num2str(Y_speed)]);

        %Scanner settings
        MovX=['F,C,I1M',num2str(X_step),',R'];
        MovY=['F,C,I2M',num2str(Y_step),',R'];
        %MovY1=['F,C,I2M',num2str(Y_step1),',R'];

        Results=zeros(Ntot,2);
        COUNT=0;

%%% SCAN First X Line %%%--------------------------------------------------
    pause(time_break_measure)

    COUNT=COUNT+1
    %%% Measure Amplitude
    fprintf(g,'OUTP?3')
    Results(COUNT,1)=str2double(fscanf(g));
    %%% Measure Phase
    fprintf(g,'OUTP?4')
    Results(COUNT,2)=str2double(fscanf(g));
    pause(time_break_tbd)

    for jj=1:X_n-1

            %%% MovX   
            fprintf(vxm,MovX)
            pause(time_break_measure)

            COUNT=COUNT+1
            %%% Measure Amplitude
            fprintf(g,'OUTP?3')
            Results(COUNT,1)=str2double(fscanf(g));
            %%% Measure Phase
            fprintf(g,'OUTP?4')
            Results(COUNT,2)=str2double(fscanf(g));
            pause(time_break_measure)


    end

%%% Complete Total Scan X and Y %%%----------------------------------------
    for ii=1:Y_n-1;

        MovX=['F,C,I1M',num2str((-1)^ii.*X_step),',R'];
        MovX_back=['F,C,I1M',num2str(-X_step*(X_n-1)),',R'];

        % fprintf(vxm,MovX_back)
        % pause(timing3)

        %%% MovY   
        fprintf(vxm,MovY)
        pause(time_break_measure)

        COUNT=COUNT+1
        %%% Measure Amplitude
        fprintf(g,'OUTP?3')
        Results(COUNT,1)=str2double(fscanf(g));
        %%% Measure Phase
        fprintf(g,'OUTP?4')
        Results(COUNT,2)=str2double(fscanf(g));
        pause(time_break_measure)


            for jj=1:X_n-1

            %%% MovX   
            fprintf(vxm,MovX)
            pause(time_break_measure)

            COUNT=COUNT+1
            %%% Measure Amplitude
            fprintf(g,'OUTP?3')
            Results(COUNT,1)=str2double(fscanf(g));
            %%% Measure Phase
            fprintf(g,'OUTP?4')
            Results(COUNT,2)=str2double(fscanf(g));
            pause(time_break_measure)

            end


        % if mod(ii,2)==1
        %   fprintf(vxm,MovY)
        %   pause(time_break_measure)
        % end

    end

%Move Back to Origin-------------------------------------------------------
    if mod(Y_n,2)==1
        BackMov=['F,C,I2M',num2str(-1*Y_step*(Y_n-1)),',I1M',num2str(-1*X_step*(X_n-1)),',R'];
        %BackMov=['F,C,I1M',num2str(-1*X_step*(X_n-1)),',I2M',num2str(-1*Y_step*(Y_n-1)),',R'];   
          fprintf(vxm,BackMov)
          pause(60)
    else
          BackMovY=['F,C,I2M',num2str(-1*Y_step*(Y_n-1)),',R'];
          fprintf(vxm,BackMovY)
          pause(60)
    end

    
%save----------------------------------------------------------------------
    DATA=struct('date',date,'NX',X_n,'X_step',X_step,'NY',Y_n,'Y_step',Y_step,'Amp',Results(:,1),'Pha',Results(:,2));
    % save(['plastic_wrap_highest_res-',date],'DATA')
    save(['Stop_Mbot_twist9_48x48_17000Hz_res_500_Jun5'],'DATA')
    
    % scans-----------------------------------
    % microphone down
    % 15-17kHz with 250Hz step sizes -- 9 scans
    % naming convention
    % 'Sbot_Mbot_twist9_48x48_(freq)Hz_res_500'
    
    % microphone up
    % 15-17kHz with 250Hz step sizes -- 9 scans
    % naming convention
    % 'Sbot_Mtop_twist9_48x48_(freq)Hz_res_500'

    toc
    clock

    instrfind
    fclose(instrfind)
    clear g
    clear vxm
