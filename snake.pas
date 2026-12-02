program SnakePascal;
{ ------------------------------------------------------------
  SNAKE - a classic arcade game for the terminal,
          written in Free Pascal.

  Controls:
    Arrow keys / WASD .... steer
    P .................... pause
    Q .................... quit
    R .................... restart (on game over)

  Eat red apples (+ points, grow). Golden suns are a timed
  bonus. The snake gets faster as you grow. Don't hit the
  walls or yourself.
  ------------------------------------------------------------ }
{$MODE OBJFPC}{$H+}
{$APPTYPE CONSOLE}

uses
  Windows, CRT, SysUtils;

const
  MaxSnake   = 4000;
  BlockCh    = #219;   { solid block   }
  AppleCh    = #254;   { small square  }
  BonusCh    = #15;    { sun / star    }
  BoxTL      = #218;
  BoxTR      = #191;
  BoxBL      = #192;
  BoxBR      = #217;
  BoxH       = #196;
  BoxV       = #179;
  DblTL      = #201;
  DblTR      = #187;
  DblBL      = #200;
  DblBR      = #188;
  DblH       = #205;
  DblV       = #186;

  ColBorder  = LightBlue;
  ColSnake   = Green;
  ColHead    = LightGreen;
  ColApple   = LightRed;
  ColBonus   = Yellow;
  ColText    = LightGray;
  ColDim     = DarkGray;
  ColAccent  = LightCyan;

type
  TPt = record
    X, Y: Integer;
  end;

const
  BigLetters: array[0..4] of array[0..4] of ShortString = (
    (' ####', '#    ', ' ### ', '    #', '#### '),
    ('#   #', '##  #', '# # #', '#  ##', '#   #'),
    (' ### ', '#   #', '#####', '#   #', '#   #'),
    ('#   #', '#  # ', '###  ', '#  # ', '#   #'),
    ('#####', '#    ', '###  ', '#    ', '#####')
  );
  LetterColors: array[0..4] of Byte = (
    LightGreen, LightCyan, Yellow, LightMagenta, LightRed
  );

var
  ScreenW, ScreenH: Integer;
  BoardW, BoardH: Integer;
  FrameX, FrameY: Integer;

  Snake: array[1..MaxSnake] of TPt;
  SnakeLen: Integer;
  DirX, DirY: Integer;
  WantDX, WantDY: Integer;

  Apple: TPt;
  Bonus: TPt;
  BonusActive: Boolean;
  BonusVisible: Boolean;
  BonusTicks: Integer;

  Score, HighScore, Eaten, Level, Speed: Integer;
  DataDir, HighScorePath: string;
  GameOverFlag: Boolean;
  QuitGame: Boolean;
  PlayAgain: Boolean;
  Paused: Boolean;

  { saved console state, so we can put everything back on exit }
  OldOutputCP, OldInputCP: UINT;
  OldCursorInfo: TConsoleCursorInfo;
  OldConsoleMode: DWORD;
  OldAttributes: Word;
  HaveCursorInfo, HaveConsoleMode, HaveAttributes: Boolean;

  { direct console output handle (bypasses CRT's broken CP437 text layer) }
  OutHandle: THandle;

{ ------------------------- drawing helpers ------------------------- }

{ The CRT unit's Write() converts extended characters by byte value
  instead of using the console code page, which garbles box drawing.
  These little wrappers talk to the Win32 console directly. }

procedure SetColor(Fg, Bg: Byte);
begin
  SetConsoleTextAttribute(OutHandle, Word(Fg or (Bg shl 4)));
end;

procedure MoveTo(X, Y: Integer);
var
  C: TCoord;
begin
  C.X := Smallint(X - 1);
  C.Y := Smallint(Y - 1);
  SetConsoleCursorPosition(OutHandle, C);
end;

procedure OutStr(const S: AnsiString);
var
  Written: DWORD;
begin
  if S <> '' then
    WriteConsoleA(OutHandle, PChar(S), Length(S), Written, nil);
end;

procedure PutCh(X, Y: Integer; C: Char; Fg, Bg: Byte);
begin
  MoveTo(X, Y);
  SetColor(Fg, Bg);
  OutStr(C);
end;

procedure PutS(X, Y: Integer; const S: string; Fg, Bg: Byte);
begin
  MoveTo(X, Y);
  SetColor(Fg, Bg);
  OutStr(S);
end;

procedure ClearScreen;
var
  Info: TConsoleScreenBufferInfo;
  Size: DWORD;
  Origin: TCoord;
  Written: DWORD;
begin
  if not GetConsoleScreenBufferInfo(OutHandle, Info) then
  begin
    ClrScr;
    Exit;
  end;
  Size := DWORD(Info.dwSize.X) * DWORD(Info.dwSize.Y);
  Origin.X := 0;
  Origin.Y := 0;
  FillConsoleOutputCharacterA(OutHandle, ' ', Size, Origin, Written);
  FillConsoleOutputAttribute(OutHandle, FOREGROUND_RED or FOREGROUND_GREEN or
    FOREGROUND_BLUE, Size, Origin, Written);
  MoveTo(1, 1);
end;

procedure PutCentered(Y: Integer; const S: string; Fg, Bg: Byte);
var
  T: string;
  X: Integer;
begin
  T := S;
  if Length(T) > ScreenW then T := Copy(T, 1, ScreenW);
  X := (ScreenW - Length(T)) div 2 + 1;
  if X < 1 then X := 1;
  PutS(X, Y, T, Fg, Bg);
end;

procedure DrawBox(X, Y, W, H: Integer; Fg: Byte);
var
  I: Integer;
begin
  PutCh(X, Y, BoxTL, Fg, 0);
  for I := 1 to W - 2 do PutCh(X + I, Y, BoxH, Fg, 0);
  PutCh(X + W - 1, Y, BoxTR, Fg, 0);

  for I := 1 to H - 2 do
  begin
    PutCh(X, Y + I, BoxV, Fg, 0);
    PutCh(X + W - 1, Y + I, BoxV, Fg, 0);
  end;

  PutCh(X, Y + H - 1, BoxBL, Fg, 0);
  for I := 1 to W - 2 do PutCh(X + I, Y + H - 1, BoxH, Fg, 0);
  PutCh(X + W - 1, Y + H - 1, BoxBR, Fg, 0);
end;

{ ------------------------- screen / layout ------------------------- }

procedure DetectScreen;
var
  Info: TConsoleScreenBufferInfo;
  W, H: Integer;
begin
  ScreenW := 80;
  ScreenH := 25;
  if GetConsoleScreenBufferInfo(GetStdHandle(STD_OUTPUT_HANDLE), Info) then
  begin
    W := Info.srWindow.Right - Info.srWindow.Left + 1;
    H := Info.srWindow.Bottom - Info.srWindow.Top + 1;
    if (W >= 20) and (H >= 10) then
    begin
      ScreenW := W;
      ScreenH := H;
    end;
  end;
end;

{ Remember the console settings we change so the game can restore them. }
procedure SetupConsole;
var
  HIn, HOut: THandle;
  Mode: DWORD;
  Info: TConsoleScreenBufferInfo;
begin
  HOut := GetStdHandle(STD_OUTPUT_HANDLE);
  HIn  := GetStdHandle(STD_INPUT_HANDLE);
  OutHandle := HOut;

  OldOutputCP := GetConsoleOutputCP;
  OldInputCP  := GetConsoleCP;
  HaveCursorInfo  := GetConsoleCursorInfo(HOut, OldCursorInfo);
  HaveConsoleMode := GetConsoleMode(HIn, OldConsoleMode);
  HaveAttributes  := GetConsoleScreenBufferInfo(HOut, Info);
  if HaveAttributes then OldAttributes := Info.wAttributes;

  { CP437 gives us the classic block / box-drawing characters. }
  SetConsoleOutputCP(437);

  { Quick-Edit freezes the game when the window is clicked. }
  if HaveConsoleMode then
  begin
    Mode := OldConsoleMode or ENABLE_EXTENDED_FLAGS;
    Mode := Mode and (not ENABLE_QUICK_EDIT_MODE);
    SetConsoleMode(HIn, Mode);
  end;

  CursorOff;
end;

procedure RestoreConsole;
begin
  if HaveConsoleMode then
    SetConsoleMode(GetStdHandle(STD_INPUT_HANDLE), OldConsoleMode);

  if HaveCursorInfo then
    SetConsoleCursorInfo(GetStdHandle(STD_OUTPUT_HANDLE), OldCursorInfo)
  else
    CursorOn;

  if OldOutputCP <> 0 then SetConsoleOutputCP(OldOutputCP);
  if OldInputCP <> 0 then SetConsoleCP(OldInputCP);
  if HaveAttributes then
    SetConsoleTextAttribute(GetStdHandle(STD_OUTPUT_HANDLE), OldAttributes);
end;

{ On a small window (or a fresh, cramped console) ask Windows to give
  us a comfortable 100x30 cell area.  Everything is best-effort: if
  the host refuses, the layout adapts to whatever space is available. }
procedure EnsureUsableWindow;
var
  H: THandle;
  Info: TConsoleScreenBufferInfo;
  R: TSmallRect;
  C: TCoord;
  CurW, CurH, WantW, WantH, MaxW, MaxH: Integer;
begin
  H := GetStdHandle(STD_OUTPUT_HANDLE);
  if not GetConsoleScreenBufferInfo(H, Info) then Exit;

  CurW := Info.srWindow.Right - Info.srWindow.Left + 1;
  CurH := Info.srWindow.Bottom - Info.srWindow.Top + 1;
  if (CurW >= 80) and (CurH >= 25) then Exit;

  WantW := 100;
  WantH := 30;
  MaxW := Info.dwMaximumWindowSize.X;
  MaxH := Info.dwMaximumWindowSize.Y;
  if (MaxW <= 0) or (MaxH <= 0) then Exit;
  if WantW > MaxW then WantW := MaxW;
  if WantH > MaxH then WantH := MaxH;
  if (WantW < 36) or (WantH < 16) then Exit;

  C.X := Info.dwSize.X;
  C.Y := Info.dwSize.Y;
  if C.X < WantW + 2 then C.X := WantW + 2;
  if C.Y < WantH + 50 then C.Y := WantH + 50;
  if C.X > 2000 then C.X := 2000;
  if C.Y > 2000 then C.Y := 2000;

  SetConsoleScreenBufferSize(H, C);

  R.Left := 0;
  R.Top := 0;
  R.Right := Smallint(WantW - 1);
  R.Bottom := Smallint(WantH - 1);
  SetConsoleWindowInfo(H, True, R);
end;

procedure ComputeLayout;
var
  MaxW, MaxH: Integer;
begin
  { Leave a margin for the frame and the HUD. }
  MaxW := ScreenW - 4;
  if MaxW < 10 then MaxW := 10;

  BoardW := ScreenW - 10;
  if BoardW > 72 then BoardW := 72;
  if BoardW < 30 then BoardW := 30;
  if BoardW > MaxW then BoardW := MaxW;

  MaxH := ScreenH - 7;
  if MaxH < 6 then MaxH := 6;

  BoardH := ScreenH - 9;
  if BoardH > 20 then BoardH := 20;
  if BoardH < 10 then BoardH := 10;
  if BoardH > MaxH then BoardH := MaxH;

  FrameX := (ScreenW - (BoardW + 2)) div 2 + 1;
  if FrameX < 1 then FrameX := 1;
  FrameY := 4;
end;

{ ------------------------- high score file ------------------------- }

procedure SaveHighScore; forward;

function ReadScoreFile(const Path: string): Integer;
var
  F: TextFile;
  V: Integer;
begin
  Result := 0;
  if not FileExists(Path) then Exit;
  AssignFile(F, Path);
  {$I-}
  Reset(F);
  if IOResult <> 0 then Exit;
  ReadLn(F, V);
  if IOResult <> 0 then V := 0;
  CloseFile(F);
  {$I+}
  IOResult;
  if (V > 0) and (V < 10000000) then Result := V;
end;

procedure LoadHighScore;
var
  Legacy: string;
  V: Integer;
begin
  HighScore := ReadScoreFile(HighScorePath);

  { Migrate a score from an older copy that stored it beside the exe. }
  if HighScore = 0 then
  begin
    Legacy := ExtractFilePath(ParamStr(0)) + 'snake_highscore.txt';
    if (Legacy <> HighScorePath) and FileExists(Legacy) then
    begin
      V := ReadScoreFile(Legacy);
      if V > 0 then
      begin
        HighScore := V;
        SaveHighScore;
      end;
    end;
  end;
end;

procedure SaveHighScore;
var
  F: TextFile;
begin
  if HighScorePath = '' then Exit;
  AssignFile(F, HighScorePath);
  {$I-}
  Rewrite(F);
  {$I+}
  if IOResult <> 0 then Exit;
  {$I-}
  WriteLn(F, HighScore);
  CloseFile(F);
  {$I+}
  IOResult;
end;

{ ------------------------- title screen ------------------------- }

procedure DrawBigTitle(TopY: Integer);
var
  L, R, C, X0, X, Y: Integer;
begin
  if ScreenW < 31 then
  begin
    PutCentered(TopY, 'S N A K E', ColHead, 0);
    Exit;
  end;

  X0 := (ScreenW - 29) div 2 + 1;
  { shadow }
  for L := 0 to 4 do
    for R := 0 to 4 do
      for C := 1 to 5 do
        if BigLetters[L][R][C] = '#' then
        begin
          X := X0 + L * 6 + C - 1;
          Y := TopY + R;
          PutCh(X + 1, Y + 1, BlockCh, ColDim, 0);
        end;
  { letters }
  for L := 0 to 4 do
  begin
    for R := 0 to 4 do
      for C := 1 to 5 do
        if BigLetters[L][R][C] = '#' then
        begin
          X := X0 + L * 6 + C - 1;
          Y := TopY + R;
          PutCh(X, Y, BlockCh, LetterColors[L], 0);
        end;
    Delay(60);
  end;
end;

procedure DrawMascot(Y: Integer);
var
  X, I: Integer;
begin
  if ScreenW < 17 then Exit;
  X := (ScreenW - 15) div 2 + 1;
  for I := 0 to 9 do
    PutCh(X + I, Y, BlockCh, ColSnake, 0);
  PutCh(X + 10, Y, BlockCh, ColHead, 0);
  PutCh(X + 14, Y, AppleCh, ColApple, 0);
end;

procedure ShowTitleScreen;
var
  TopY: Integer;
begin
  ClearScreen;
  SetColor(ColText, 0);

  TopY := 4;
  if ScreenH >= 28 then TopY := 6;
  if ScreenH < 22 then TopY := 2;

  DrawBigTitle(TopY);

  PutCentered(TopY + 7,  'A TERMINAL CLASSIC, REWRITTEN IN FREE PASCAL', ColAccent, 0);
  PutCentered(TopY + 9,  'EAT APPLES. GROW LONGER. DON''T BITE YOURSELF.', ColText, 0);
  PutCentered(TopY + 10, 'ARROWS / WASD : MOVE      P : PAUSE      Q : QUIT', ColDim, 0);
  PutCentered(TopY + 11, 'THE GOLDEN SUN IS A TIMED +50 BONUS', ColDim, 0);

  DrawMascot(TopY + 13);

  PutCentered(TopY + 15, 'HIGH SCORE   ' + Format('%.5d', [HighScore]), Yellow, 0);
  PutCentered(ScreenH - 1, 'ESC : EXIT', ColDim, 0);
end;

procedure WaitForStart;
var
  K: Char;
  Lit: Boolean;
begin
  Lit := True;
  repeat
    if Lit then
      PutCentered(ScreenH - 2, 'PRESS ANY KEY TO START', Yellow, 0)
    else
      PutCentered(ScreenH - 2, 'PRESS ANY KEY TO START', Brown, 0);
    Lit := not Lit;
    Delay(400);

    if KeyPressed then
    begin
      K := ReadKey;
      if K = #0 then ReadKey;
      if K = #27 then QuitGame := True;
      Break;
    end;
  until False;
end;

{ ------------------------- game board ------------------------- }

procedure DrawFrame;
var
  I: Integer;
begin
  PutCh(FrameX, FrameY, DblTL, ColBorder, 0);
  for I := 1 to BoardW do PutCh(FrameX + I, FrameY, DblH, ColBorder, 0);
  PutCh(FrameX + BoardW + 1, FrameY, DblTR, ColBorder, 0);

  for I := 1 to BoardH do
  begin
    PutCh(FrameX, FrameY + I, DblV, ColBorder, 0);
    PutCh(FrameX + BoardW + 1, FrameY + I, DblV, ColBorder, 0);
  end;

  PutCh(FrameX, FrameY + BoardH + 1, DblBL, ColBorder, 0);
  for I := 1 to BoardW do PutCh(FrameX + I, FrameY + BoardH + 1, DblH, ColBorder, 0);
  PutCh(FrameX + BoardW + 1, FrameY + BoardH + 1, DblBR, ColBorder, 0);
end;

procedure DrawHeader;
var
  S: string;
  HintX, X: Integer;
begin
  X := FrameX;
  if BoardW >= 48 then
  begin
    PutS(X, 2, 'SNAKE', ColAccent, 0);
    Inc(X, 5);
    PutS(X, 2, '   SCORE ', ColDim, 0);
    Inc(X, 9);
    S := Format('%.5d', [Score]);
    PutS(X, 2, S, Yellow, 0);
    Inc(X, Length(S));
    PutS(X, 2, '   HIGH ', ColDim, 0);
    Inc(X, 8);
    S := Format('%.5d', [HighScore]);
    PutS(X, 2, S, ColAccent, 0);
    Inc(X, Length(S));
    PutS(X, 2, '   LEVEL ', ColDim, 0);
    Inc(X, 9);
    PutS(X, 2, Format('%.2d', [Level]), ColHead, 0);
  end
  else
  begin
    PutS(X, 2, 'SCORE ', ColDim, 0);
    Inc(X, 6);
    S := Format('%.5d', [Score]);
    PutS(X, 2, S, Yellow, 0);
    Inc(X, Length(S));
    PutS(X, 2, '  HI ', ColDim, 0);
    Inc(X, 5);
    PutS(X, 2, Format('%.5d', [HighScore]), ColAccent, 0);
  end;

  S := '[P]AUSE   [Q]UIT';
  HintX := FrameX + BoardW + 2 - Length(S);
  if HintX > FrameX + 46 then
    PutS(HintX, 2, S, ColDim, 0);
end;

procedure DrawFooter;
var
  Y: Integer;
begin
  Y := FrameY + BoardH + 2;
  PutS(FrameX, Y, AppleCh + ' +' + IntToStr(10 + Level * 2), ColApple, 0);
  PutS(FrameX + 9, Y, BonusCh + ' +50', ColBonus, 0);
  if BoardW >= 46 then
    PutS(FrameX + 17, Y, 'ARROWS / WASD TO MOVE', ColDim, 0);
end;

function CellScreenX(X: Integer): Integer;
begin
  Result := FrameX + X;
end;

function CellScreenY(Y: Integer): Integer;
begin
  Result := FrameY + Y;
end;

{ ------------------------- round logic ------------------------- }

procedure RedrawAll;
var
  I: Integer;
begin
  ClearScreen;
  SetColor(ColText, 0);
  DrawFrame;
  DrawHeader;
  DrawFooter;

  PutCh(CellScreenX(Apple.X), CellScreenY(Apple.Y), AppleCh, ColApple, 0);
  if BonusActive and BonusVisible then
    PutCh(CellScreenX(Bonus.X), CellScreenY(Bonus.Y), BonusCh, ColBonus, 0);

  for I := SnakeLen downto 1 do
    if I = 1 then
      PutCh(CellScreenX(Snake[I].X), CellScreenY(Snake[I].Y), BlockCh, ColHead, 0)
    else
      PutCh(CellScreenX(Snake[I].X), CellScreenY(Snake[I].Y), BlockCh, ColSnake, 0);
end;

function SnakeAt(X, Y: Integer): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 1 to SnakeLen do
    if (Snake[I].X = X) and (Snake[I].Y = Y) then
    begin
      Result := True;
      Exit;
    end;
end;

procedure SpawnApple;
var
  P: TPt;
  Tries: Integer;
begin
  for Tries := 1 to 5000 do
  begin
    P.X := Random(BoardW) + 1;
    P.Y := Random(BoardH) + 1;
    if SnakeAt(P.X, P.Y) then Continue;
    if BonusActive and (Bonus.X = P.X) and (Bonus.Y = P.Y) then Continue;
    Apple := P;
    PutCh(CellScreenX(P.X), CellScreenY(P.Y), AppleCh, ColApple, 0);
    Exit;
  end;
end;

procedure SpawnBonus;
var
  P: TPt;
  Tries: Integer;
begin
  for Tries := 1 to 5000 do
  begin
    P.X := Random(BoardW) + 1;
    P.Y := Random(BoardH) + 1;
    if SnakeAt(P.X, P.Y) then Continue;
    if (P.X = Apple.X) and (P.Y = Apple.Y) then Continue;
    Bonus := P;
    BonusActive := True;
    BonusVisible := True;
    BonusTicks := 45 + Random(20);
    PutCh(CellScreenX(P.X), CellScreenY(P.Y), BonusCh, ColBonus, 0);
    Exit;
  end;
end;

procedure UpdateBonus;
begin
  if not BonusActive then Exit;
  Dec(BonusTicks);
  if BonusTicks <= 0 then
  begin
    if BonusVisible then
      PutCh(CellScreenX(Bonus.X), CellScreenY(Bonus.Y), ' ', Black, 0);
    BonusActive := False;
    BonusVisible := False;
    Exit;
  end;
  if (BonusTicks mod 6) = 0 then
  begin
    BonusVisible := not BonusVisible;
    if BonusVisible then
      PutCh(CellScreenX(Bonus.X), CellScreenY(Bonus.Y), BonusCh, ColBonus, 0)
    else
      PutCh(CellScreenX(Bonus.X), CellScreenY(Bonus.Y), ' ', Black, 0);
  end;
end;

procedure InitRound;
var
  CX, CY: Integer;
begin
  Score := 0;
  Eaten := 0;
  Level := 1;
  Speed := 150;
  SnakeLen := 4;
  CX := BoardW div 2;
  CY := BoardH div 2;
  Snake[1].X := CX + 1; Snake[1].Y := CY;
  Snake[2].X := CX;     Snake[2].Y := CY;
  Snake[3].X := CX - 1; Snake[3].Y := CY;
  Snake[4].X := CX - 2; Snake[4].Y := CY;
  DirX := 1; DirY := 0;
  WantDX := 1; WantDY := 0;
  BonusActive := False;
  BonusVisible := False;
  BonusTicks := 0;
  GameOverFlag := False;
  Paused := False;
  QuitGame := False;
  PlayAgain := True;
  SpawnApple;
end;

procedure SetDirection(NX, NY: Integer);
begin
  if (NX <> 0) and (DirY <> 0) then
  begin
    WantDX := NX;
    WantDY := 0;
  end
  else if (NY <> 0) and (DirX <> 0) then
  begin
    WantDX := 0;
    WantDY := NY;
  end;
end;

procedure StepSnake;
var
  Head: TPt;
  OldTail: TPt;
  Growing, BonusEaten: Boolean;
  I, LastCheck: Integer;
begin
  DirX := WantDX;
  DirY := WantDY;

  Head.X := Snake[1].X + DirX;
  Head.Y := Snake[1].Y + DirY;

  if (Head.X < 1) or (Head.X > BoardW) or (Head.Y < 1) or (Head.Y > BoardH) then
  begin
    GameOverFlag := True;
    Exit;
  end;

  Growing := (Head.X = Apple.X) and (Head.Y = Apple.Y);

  if Growing then LastCheck := SnakeLen else LastCheck := SnakeLen - 1;
  for I := 1 to LastCheck do
    if (Snake[I].X = Head.X) and (Snake[I].Y = Head.Y) then
    begin
      GameOverFlag := True;
      Exit;
    end;

  BonusEaten := BonusActive and (Head.X = Bonus.X) and (Head.Y = Bonus.Y);
  if BonusEaten then
  begin
    Inc(Score, 50);
    BonusActive := False;
    BonusVisible := False;
  end;

  if Growing then
  begin
    if SnakeLen < MaxSnake then Inc(SnakeLen);
    Inc(Eaten);
    Inc(Score, 10 + Level * 2);
    Level := 1 + Eaten div 5;
    Speed := 150 - (Eaten div 2) * 7;
    if Speed < 55 then Speed := 55;
  end
  else
  begin
    OldTail := Snake[SnakeLen];
    PutCh(CellScreenX(OldTail.X), CellScreenY(OldTail.Y), ' ', Black, 0);
  end;

  for I := SnakeLen downto 2 do
    Snake[I] := Snake[I - 1];
  Snake[1] := Head;

  PutCh(CellScreenX(Head.X), CellScreenY(Head.Y), BlockCh, ColHead, 0);
  PutCh(CellScreenX(Snake[2].X), CellScreenY(Snake[2].Y), BlockCh, ColSnake, 0);

  if Growing then
  begin
    SpawnApple;
    if (not BonusActive) and (Random(100) < 28) then
      SpawnBonus;
  end;

  DrawHeader;
end;

procedure HandleKey(K: Char);
begin
  case K of
    'w', 'W': SetDirection(0, -1);
    's', 'S': SetDirection(0, 1);
    'a', 'A': SetDirection(-1, 0);
    'd', 'D': SetDirection(1, 0);
    'p', 'P': Paused := True;
    'q', 'Q': QuitGame := True;
  end;
end;

procedure DoPause;
var
  K: Char;
  BW, BH, BX, BY, I: Integer;
begin
  BW := 24;
  BH := 5;
  if BW > BoardW - 4 then BW := BoardW - 4;
  BX := FrameX + (BoardW - BW) div 2;
  BY := FrameY + (BoardH - BH) div 2;

  for I := 0 to BH - 1 do
    PutS(BX, BY + I, StringOfChar(' ', BW), Black, 0);

  DrawBox(BX, BY, BW, BH, LightCyan);
  PutS(BX + (BW - 8) div 2, BY + 1, 'PAUSED', Yellow, 0);
  PutS(BX + (BW - 17) div 2, BY + 2, 'P : RESUME   Q : QUIT', ColText, 0);

  repeat
    Delay(30);
    if KeyPressed then
    begin
      K := ReadKey;
      if K = #0 then
        ReadKey
      else if (K = 'p') or (K = 'P') then
        Break
      else if (K = 'q') or (K = 'Q') then
      begin
        QuitGame := True;
        Break;
      end;
    end;
  until False;

  RedrawAll;
end;

procedure ShowGameOver;
var
  BW, BH, BX, BY, I: Integer;
  K: Char;
  NewHigh: Boolean;
begin
  NewHigh := Score > HighScore;
  if NewHigh then
  begin
    HighScore := Score;
    SaveHighScore;
  end;

  BW := 36;
  if BW > BoardW - 4 then BW := BoardW - 4;
  if BW < 26 then BW := 26;
  BH := 9;
  BX := FrameX + (BoardW - BW) div 2;
  BY := FrameY + (BoardH - BH) div 2;

  for I := 0 to BH - 1 do
    PutS(BX, BY + I, StringOfChar(' ', BW), Black, 0);

  DrawBox(BX, BY, BW, BH, ColBorder);
  PutS(BX + (BW - 9) div 2, BY + 1, 'GAME OVER', LightRed, 0);
  PutS(BX + (BW - Length('SCORE   ' + Format('%.5d', [Score]))) div 2, BY + 3,
       'SCORE   ' + Format('%.5d', [Score]), ColText, 0);
  PutS(BX + (BW - Length('BEST    ' + Format('%.5d', [HighScore]))) div 2, BY + 4,
       'BEST    ' + Format('%.5d', [HighScore]), ColAccent, 0);

  if NewHigh then
    PutS(BX + (BW - Length('*** NEW HIGH SCORE ***')) div 2, BY + 6,
         '*** NEW HIGH SCORE ***', Yellow, 0)
  else
    PutS(BX + (BW - Length('LENGTH  ' + IntToStr(SnakeLen))) div 2, BY + 6,
         'LENGTH  ' + IntToStr(SnakeLen), ColDim, 0);

  PutS(BX + (BW - 17) div 2, BY + 7, '[R]ESTART   [Q]UIT', ColDim, 0);

  repeat
    Delay(30);
    if KeyPressed then
    begin
      K := ReadKey;
      if K = #0 then
      begin
        ReadKey;
        Continue;
      end;
      if (K = 'r') or (K = 'R') or (K = #13) then
      begin
        PlayAgain := True;
        Break;
      end;
      if (K = 'q') or (K = 'Q') or (K = #27) then
      begin
        PlayAgain := False;
        QuitGame := True;
        Break;
      end;
    end;
  until False;
end;

procedure PlayRound;
var
  K: Char;
  Waited: Integer;
begin
  InitRound;
  RedrawAll;

  repeat
    StepSnake;
    if GameOverFlag or QuitGame then Break;

    Waited := 0;
    while Waited < Speed do
    begin
      if KeyPressed then
      begin
        K := ReadKey;
        if K = #0 then
        begin
          K := ReadKey;
          case K of
            #72: SetDirection(0, -1);
            #80: SetDirection(0, 1);
            #75: SetDirection(-1, 0);
            #77: SetDirection(1, 0);
          end;
        end
        else
          HandleKey(K);

        if QuitGame then Break;
        if Paused then
        begin
          Paused := False;
          DoPause;
        end;
      end;

      Delay(8);
      Inc(Waited, 8);
    end;
  until GameOverFlag or QuitGame;

  if not QuitGame then
    ShowGameOver;
end;

{ ------------------------------ main ------------------------------ }

begin
  Randomize;

  { Keep the high score in the user profile when possible.  This works
    even when the game lives in a read-only folder (e.g. Program Files). }
  DataDir := GetEnvironmentVariable('APPDATA');
  if DataDir <> '' then
  begin
    DataDir := IncludeTrailingPathDelimiter(DataDir) + 'PascalSnake';
    if not ForceDirectories(DataDir) then
      DataDir := ExtractFilePath(ParamStr(0));
  end
  else
    DataDir := ExtractFilePath(ParamStr(0));
  HighScorePath := IncludeTrailingPathDelimiter(DataDir) + 'snake_highscore.txt';
  LoadHighScore;

  SetupConsole;
  DetectScreen;
  EnsureUsableWindow;
  DetectScreen;
  ComputeLayout;

  ClearScreen;
  SetColor(ColText, 0);
  ShowTitleScreen;
  WaitForStart;

  while not QuitGame do
  begin
    PlayRound;
    if QuitGame then Break;
    if not PlayAgain then Break;
  end;

  ClearScreen;
  RestoreConsole;
  SetColor(ColText, 0);
  MoveTo(1, 1);
  OutStr('Thanks for playing SNAKE in Pascal!');
  if HighScore > 0 then
  begin
    MoveTo(1, 2);
    OutStr('High score: ' + IntToStr(HighScore));
  end;
  MoveTo(1, 4);
  OutStr('Press Enter to close...');
  ReadLn;
end.
