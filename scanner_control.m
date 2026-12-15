%scanner control code

%clear remaining variable values in the working space
%start a stopwatch
clear all;
tic

%scan constants------------------------------------------------------------
    steps_per_meter = 157483.16; %number of steps the scanner takes per meter
    
    X_scan_dist = 0.34; %scan dimensions in meters
    X_step = 500; %steps per move
    X_move_resolution = X_step/steps_per_meter; %spatial resolution of each move
    X_n = round(X_scan_dist*steps_per_meter/X_step); %total number of moves
    X_speed = 2000; %steps taken per second

    Y_scan_dist = 0.39; %scan dimensions in meters
    Y_step = 500; %steps per move
    Y_move_resolution = Y_step/steps_per_meter; %spatial resolution of each move
    Y_n = round(Y_scan_dist*steps_per_meter/Y_step); %total number of moves
    Y_speed = 2000; %steps taken per second

    time_break_measure = 1; %Break time to take each measurement
    time_break_tbd = 1.5; %tbd
    time_break_reset = 25; %break after each full scan is performed, positioner moves back to origin 
    
    %move testing------
    % Y_n = 5;
    % X_n = 5;
    
    Ntot=X_n*Y_n; %Total number

%connect to lock-in amp and scanner----------------------------------------
    %Open GPIB Lock-in (if adress change enter command "tmtool" and scan GPIB) 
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
