program cmatrix;
{$MODE OBJFPC}{$H+}

{ CMATRIX - the classic "digital rain" effect, in Free Pascal.
  Direct Win32 console output is used so the glyphs render correctly
  on every Windows version, independent of the CRT text layer. }

uses
  Windows, CRT, SysUtils;

const
  FrameDelayMs = 30;

type
  TCharInfo = packed record
    Ch: WideChar;
    Attr: Word;
  end;

  TRainCol = record
    Head: Integer;
    Trail: Integer;
    Speed: Integer;
    Counter: Integer;
  end;

var
  OutHandle, InHandle: THandle;
  OldOutputCP, OldInputCP: UINT;
  OldCursorInfo: TConsoleCursorInfo;
  OldConsoleMode: DWORD;
  OldAttributes: Word;
  HaveCursorInfo, HaveConsoleMode, HaveAttributes: Boolean;

  Glyphs: array of WideChar;
  Buf: array of TCharInfo;
  Grid: array of WideChar;
  Cols: array of TRainCol;

  ScrW, ScrH: Integer;
  ViewRect: TSmallRect;

{ ----------------------- direct console I/O ----------------------- }

function K32WriteConsoleOutputW(hConsoleOutput: THandle; lpBuffer: Pointer;
  dwBufferSize, dwBufferCoord: TCoord; lpWriteRegion: PSmallRect): BOOL;
  stdcall; external 'kernel32.dll' name 'WriteConsoleOutputW';

function K32WriteConsoleA(hConsoleOutput: THandle; lpBuffer: Pointer;
  nNumberOfCharsToWrite: DWORD; var lpNumberOfCharsWritten: DWORD;
  lpReserved: Pointer): BOOL;
  stdcall; external 'kernel32.dll' name 'WriteConsoleA';

procedure MoveTo(X, Y: Integer);
var
  C: TCoord;
begin
  C.X := Smallint(X);
  C.Y := Smallint(Y);
  SetConsoleCursorPosition(OutHandle, C);
end;

procedure OutStr(const S: AnsiString);
var
  Written: DWORD;
begin
  if S <> '' then
    K32WriteConsoleA(OutHandle, PChar(S), Length(S), Written, nil);
end;

procedure CursorOff;
var
  Info: TConsoleCursorInfo;
begin
  if GetConsoleCursorInfo(OutHandle, Info) then
  begin
    Info.bVisible := False;
    SetConsoleCursorInfo(OutHandle, Info);
  end;
end;

procedure CursorOn;
var
  Info: TConsoleCursorInfo;
begin
  if GetConsoleCursorInfo(OutHandle, Info) then
  begin
    Info.bVisible := True;
    SetConsoleCursorInfo(OutHandle, Info);
  end;
end;

procedure SetupConsole;
var
  Mode: DWORD;
  Info: TConsoleScreenBufferInfo;
begin
  OutHandle := GetStdHandle(STD_OUTPUT_HANDLE);
  InHandle := GetStdHandle(STD_INPUT_HANDLE);

  OldOutputCP := GetConsoleOutputCP;
  OldInputCP := GetConsoleCP;
  HaveCursorInfo := GetConsoleCursorInfo(OutHandle, OldCursorInfo);
  HaveConsoleMode := GetConsoleMode(InHandle, OldConsoleMode);
  HaveAttributes := GetConsoleScreenBufferInfo(OutHandle, Info);
  if HaveAttributes then OldAttributes := Info.wAttributes;

  { Quick-Edit would freeze the effect if the window is clicked. }
  if HaveConsoleMode then
  begin
    Mode := OldConsoleMode or ENABLE_EXTENDED_FLAGS;
    Mode := Mode and (not ENABLE_QUICK_EDIT_MODE);
    SetConsoleMode(InHandle, Mode);
  end;

  CursorOff;
  SetConsoleTitleA('CMATRIX - Pascal');
end;

procedure RestoreConsole;
begin
  if HaveConsoleMode then
    SetConsoleMode(InHandle, OldConsoleMode);
  if HaveCursorInfo then
    SetConsoleCursorInfo(OutHandle, OldCursorInfo)
  else
    CursorOn;
  if OldOutputCP <> 0 then SetConsoleOutputCP(OldOutputCP);
  if OldInputCP <> 0 then SetConsoleCP(OldInputCP);
  if HaveAttributes then
    SetConsoleTextAttribute(OutHandle, OldAttributes);
end;

function CtrlHandler(dwCtrlType: DWORD): BOOL; stdcall;
begin
  Result := False;
  if (dwCtrlType = CTRL_C_EVENT) or (dwCtrlType = CTRL_BREAK_EVENT) or
     (dwCtrlType = CTRL_CLOSE_EVENT) then
  begin
    RestoreConsole;
    Result := True;
    ExitProcess(0);
  end;
end;

{ --------------------------- glyph set --------------------------- }

procedure AddGlyph(C: WideChar);
begin
  SetLength(Glyphs, Length(Glyphs) + 1);
  Glyphs[High(Glyphs)] := C;
end;

procedure AddRange(A, B: Integer);
var
  C: Integer;
begin
  for C := A to B do
    AddGlyph(WideChar(Word(C)));
end;

procedure BuildGlyphs;
begin
  SetLength(Glyphs, 0);
  AddRange(Ord('0'), Ord('9'));
  AddRange(Ord('A'), Ord('Z'));
  AddRange(Ord('a'), Ord('z'));
  AddRange(33, 47);
  AddRange(58, 64);
  AddRange(91, 96);
  AddRange(123, 126);
  AddRange($03B1, $03C9);  { Greek lowercase }
  AddRange($0391, $03A1);  { Greek uppercase, skip unassigned $03A2 }
  AddRange($03A3, $03A9);
  AddGlyph(WideChar(Word($2591)));  { light shade }
  AddGlyph(WideChar(Word($2592)));  { medium shade }
  AddGlyph(WideChar(Word($2593)));  { dark shade }
  AddGlyph(WideChar(Word($2588)));  { full block }
  AddGlyph(WideChar(Word($25A0)));  { black square }
  AddGlyph(WideChar(Word($25A1)));  { white square }
  AddGlyph(WideChar(Word($2190)));  { left arrow }
  AddGlyph(WideChar(Word($2191)));  { up arrow }
  AddGlyph(WideChar(Word($2192)));  { right arrow }
  AddGlyph(WideChar(Word($2193)));  { down arrow }
  AddGlyph(WideChar(Word($00A5)));  { yen }
  AddGlyph(WideChar(Word($00A3)));  { pound }
  AddGlyph(WideChar(Word($00A7)));  { section }
  AddGlyph(WideChar(Word($00B1)));  { plus-minus }
  AddGlyph(WideChar(Word($00D7)));  { multiply }
  AddGlyph(WideChar(Word($00F7)));  { divide }
end;

function RandomGlyph: WideChar;
begin
  Result := Glyphs[Random(Length(Glyphs))];
end;

{ --------------------------- rain state --------------------------- }

procedure AllocateGrid;
begin
  SetLength(Buf, ScrW * ScrH);
  SetLength(Grid, ScrW * ScrH);
  SetLength(Cols, ScrW);
end;

procedure InitColumns;
var
  X: Integer;
begin
  for X := 0 to ScrW - 1 do
  begin
    Cols[X].Head := Random(ScrH * 2) - ScrH;
    Cols[X].Trail := 6 + Random(12);
    Cols[X].Speed := 1 + Random(3);
    Cols[X].Counter := Random(Cols[X].Speed);
  end;
end;

procedure ClearGrid;
var
  I: Integer;
begin
  for I := 0 to Length(Grid) - 1 do
  begin
    Grid[I] := ' ';
    Buf[I].Ch := ' ';
    Buf[I].Attr := 0;
  end;
end;

procedure ResetColumn(X: Integer);
var
  Y: Integer;
begin
  for Y := 0 to ScrH - 1 do
    Grid[Y * ScrW + X] := ' ';
  Cols[X].Head := -Random(ScrH) - 1;
  Cols[X].Trail := 6 + Random(12);
  Cols[X].Speed := 1 + Random(3);
  Cols[X].Counter := Random(Cols[X].Speed);
end;

procedure SyncWindow;
var
  Info: TConsoleScreenBufferInfo;
  NewW, NewH: Integer;
  SizeChanged: Boolean;
begin
  if not GetConsoleScreenBufferInfo(OutHandle, Info) then Exit;
  NewW := Info.srWindow.Right - Info.srWindow.Left + 1;
  NewH := Info.srWindow.Bottom - Info.srWindow.Top + 1;
  if (NewW < 1) or (NewH < 1) then Exit;

  SizeChanged := (NewW <> ScrW) or (NewH <> ScrH);
  ViewRect := Info.srWindow;
  if SizeChanged then
  begin
    ScrW := NewW;
    ScrH := NewH;
    AllocateGrid;
    InitColumns;
    ClearGrid;
  end;
end;

procedure UpdateRain;
var
  X, Y: Integer;
begin
  for X := 0 to ScrW - 1 do
  begin
    Dec(Cols[X].Counter);
    if Cols[X].Counter <= 0 then
    begin
      Cols[X].Counter := Cols[X].Speed;
      Inc(Cols[X].Head);

      { clear the cell that has just fallen out of the tail }
      Y := Cols[X].Head - Cols[X].Trail - 1;
      if (Y >= 0) and (Y < ScrH) then
        Grid[Y * ScrW + X] := ' ';

      { the whole drop is below the screen: start a new one }
      if Cols[X].Head - Cols[X].Trail >= ScrH then
        ResetColumn(X);
    end;
  end;
end;

procedure RenderRain;
var
  X, Y, D, Idx: Integer;
  Attr: Word;
  NewChance: Real;
  BufSize, BufCoord: TCoord;
  Region: TSmallRect;
begin
  for Idx := 0 to Length(Buf) - 1 do
  begin
    Buf[Idx].Ch := ' ';
    Buf[Idx].Attr := 0;
  end;

  for X := 0 to ScrW - 1 do
  begin
    for D := 0 to Cols[X].Trail do
    begin
      Y := Cols[X].Head - D;
      if (Y < 0) or (Y >= ScrH) then Continue;
      Idx := Y * ScrW + X;

      { dissolve the far end of the trail }
      if (D > (Cols[X].Trail * 2) div 3) and (Random < 0.30) then
        Continue;

      if D = 0 then
        NewChance := 0.35
      else
        NewChance := 0.12;

      if (Grid[Idx] = ' ') or (Random < NewChance) then
        Grid[Idx] := RandomGlyph;

      if D = 0 then
        Attr := FOREGROUND_RED or FOREGROUND_GREEN or FOREGROUND_BLUE or FOREGROUND_INTENSITY
      else if D <= 2 then
        Attr := FOREGROUND_GREEN or FOREGROUND_INTENSITY
      else if Random < 0.15 then
        Attr := FOREGROUND_GREEN or FOREGROUND_INTENSITY
      else
        Attr := FOREGROUND_GREEN;

      Buf[Idx].Ch := Grid[Idx];
      Buf[Idx].Attr := Attr;
    end;
  end;

  BufSize.X := Smallint(ScrW);
  BufSize.Y := Smallint(ScrH);
  BufCoord.X := 0;
  BufCoord.Y := 0;
  Region := ViewRect;
  K32WriteConsoleOutputW(OutHandle, @Buf[0], BufSize, BufCoord, @Region);
end;

procedure ClearWindow(Attr: Word);
var
  I: Integer;
  BufSize, BufCoord: TCoord;
  Region: TSmallRect;
begin
  if (ScrW <= 0) or (ScrH <= 0) then Exit;
  for I := 0 to Length(Buf) - 1 do
  begin
    Buf[I].Ch := ' ';
    Buf[I].Attr := Attr;
  end;
  BufSize.X := Smallint(ScrW);
  BufSize.Y := Smallint(ScrH);
  BufCoord.X := 0;
  BufCoord.Y := 0;
  Region := ViewRect;
  K32WriteConsoleOutputW(OutHandle, @Buf[0], BufSize, BufCoord, @Region);
end;

procedure Farewell;
begin
  if (ScrW > 0) and (ScrH > 0) then
    ClearWindow(0);

  RestoreConsole;
  CursorOn;

  SetConsoleTextAttribute(OutHandle, FOREGROUND_GREEN or FOREGROUND_INTENSITY);
  MoveTo(ViewRect.Left, ViewRect.Top);
  OutStr('THE MATRIX HAS YOU.');
  MoveTo(ViewRect.Left, ViewRect.Top + 2);
  OutStr('Press Enter to close...');
  ReadLn;

  if HaveAttributes then
    SetConsoleTextAttribute(OutHandle, OldAttributes);
end;

var
  K: Char;
  Quit: Boolean;
begin
  Randomize;
  SetupConsole;
  SetConsoleCtrlHandler(@CtrlHandler, True);
  BuildGlyphs;

  ScrW := 0;
  ScrH := 0;
  SyncWindow;
  if (ScrW <= 0) or (ScrH <= 0) then
  begin
    ScrW := 80;
    ScrH := 25;
    ViewRect.Left := 0;
    ViewRect.Top := 0;
    ViewRect.Right := 79;
    ViewRect.Bottom := 24;
    AllocateGrid;
    InitColumns;
    ClearGrid;
  end;

  Quit := False;
  repeat
    SyncWindow;
    UpdateRain;
    RenderRain;
    Sleep(FrameDelayMs);

    while KeyPressed do
    begin
      K := ReadKey;
      if K = #0 then
      begin
        ReadKey;  { consume extended-key scan code }
        Continue;
      end;
      if (K = #27) or (K = 'q') or (K = 'Q') then
      begin
        Quit := True;
        Break;
      end;
    end;
  until Quit;

  Farewell;
end.
