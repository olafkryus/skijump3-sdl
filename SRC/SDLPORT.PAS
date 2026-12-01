unit SDLPort;

interface

  type TPalette = Array[0..255,0..2] of byte;
  type TCloseCallback = procedure;

  function GetVersion : string;
  procedure WritePortInfo;
  procedure WriteNewShortkeys;

  procedure Init;
  procedure InitGraphics;
  procedure DeinitGraphics;
  procedure Deinit;

  procedure SetCloseCallback(callback : TCloseCallback);
  procedure SetPalette(input : TPalette);
  procedure SetSwRendering(enabled : boolean);
  procedure Render(buffer : array of byte);
  procedure WaitRaster;

  function KeyPressed : boolean;
  procedure WaitForKeyPress(var ch1, ch2 : char);
  procedure SetTextInputRect(x, y, w, h : integer);
  procedure StartTextInput;
  procedure StopTextInput;
  procedure GetTextInput(var ch1, ch2 : char);

  procedure Wait(ticks : integer);

implementation

  uses sdl2;
  const version: string = 'SP5';
        xRes = 320;
        yRes = 200;
        targetFrames = 70;
        aspectRes: real = xRes / yRes;
        msPerTick: real = 1000 / 18.2065; { typical IBM PC PIT system clock tick rate }

  var windowMultiplier: integer;
      window: PSDL_Window;
      renderer: PSDL_Renderer;
      originalSurface: PSDL_Surface;
      displaySurface: PSDL_Surface;
      displayTexture: PSDL_Texture;
      palette: array[0..255] of TSDL_Color;
      renderDestRect: TSDL_Rect;

      windowResized: boolean;
      fullScreen: boolean;
      aspect: real;

      timer: TSDL_TimerID;
      frameCount, lastFrameCount, subFrameCount, lastFrameTick: LongInt;
      closeCallback: TCloseCallback;

      swRendering: boolean;

      textInputBuffer: UTF8String;

function TimerCallback(interval: UInt32; param: Pointer): UInt32; cdecl;
var frameIntervalMs, nowMs, elapsed : LongInt;
begin
  frameIntervalMs := 1000 div targetFrames;
  nowMs := SDL_GetTicks();
  elapsed := nowMs - lastFrameTick;
  if (elapsed >= frameIntervalMs) then
  begin
    lastFrameTick := nowMs;
    subFrameCount += elapsed;

    while (subFrameCount >= frameIntervalMs) do
    begin
        dec(subFrameCount, frameIntervalMs);
        inc(framecount);
    end;
  end;
  TimerCallback:=interval;
end;

procedure GetRenderRect(var rect : TSDL_Rect);
var windowW, windowH, h, w: LongInt;
begin
  SDL_GetRendererOutputSize(renderer, @windowW, @windowH);
  if (windowW / windowH <= aspect) then
  begin
    h := round(windowW / aspect);
    rect.x := 0;
    rect.y := (windowH - h) div 2;
    rect.w := windowW;
    rect.h := h;
  end
  else
  begin
    w := round(windowH * aspect);
    rect.x := (windowW - w) div 2;
    rect.y := 0;
    rect.w := w;
    rect.h := windowH;
  end;
end;

procedure RefreshRendering;
begin
  GetRenderRect(renderDestRect);
end;

procedure ResetWindowSize;
begin
  SDL_SetWindowSize(window, xRes * windowMultiplier, Round(yRes * windowMultiplier * aspectRes / aspect));
  windowResized := true;
end;

function GetVersion: string;
begin
  GetVersion := version;
end;

procedure WritePortInfo;
begin
  writeln('Ported to SDL2 by Suomipelit (https://suomipelit.github.io)');
end;

procedure WriteNewShortkeys;
begin
  writeln('New shortkeys:');
  writeln(' * Alt+Enter          : Toggle fullscreen');
  writeln(' * Alt+(Keypad) Plus  : Increase window size');
  writeln(' * Alt+(Keypad) Minus : Decrease window size');
  writeln(' * Alt+R              : Reset window if stretched');
  writeln(' * Alt+A              : Toggle 4:3 aspect ratio');
  writeln(' * G to L             : Improved menu navigation');
  writeln(' * F5                 : Reset wind in practice');
end;

procedure Init;
begin
  windowMultiplier := 2;
  aspect := aspectRes;
  swRendering := false;
  textInputBuffer := UTF8String('');
end;

procedure InitGraphics;
var rendererFlags : UInt32;
begin
  rendererFlags := 0;

  if SDL_Init( SDL_INIT_VIDEO or SDL_INIT_TIMER ) < 0 then HALT;

  window := SDL_CreateWindow('Ski Jump International v3',
            SDL_WINDOWPOS_UNDEFINED,
            SDL_WINDOWPOS_UNDEFINED,
            xRes * windowMultiplier,
            yRes * windowMultiplier,
            SDL_WINDOW_SHOWN or SDL_WINDOW_RESIZABLE);
  if window = nil then Halt;

  if (swRendering = true) then
  begin
    rendererFlags := rendererFlags OR SDL_RENDERER_SOFTWARE;
  end;

  renderer := SDL_CreateRenderer(window, -1, rendererFlags);
  if renderer = nil then Halt;

  // 8-bit surface for original data
  originalSurface := SDL_CreateRGBSurface(0, xRes, yRes, 8, 0, 0, 0, 0);
  if originalSurface = nil then Halt;

  // 32-bit display surface for converting 8-bit data to 32-bit
  displaySurface := SDL_CreateRGBSurface(0, xRes, yRes, 32, 0, 0, 0, 0);
  if displaySurface = nil then Halt;

  // Finally a texture for displaying 32-bit display data
  displayTexture := SDL_CreateTexture(renderer,
                 SDL_PIXELFORMAT_RGBA8888,
                 SDL_TEXTUREACCESS_STREAMING,
                 xRes,
                 yRes);
  if displayTexture = nil then Halt;

  RefreshRendering();

  windowResized := false;
  fullScreen := false;

  frameCount := 0;
  lastFrameCount := 0;
  subFrameCount := 0;
  lastFrameTick := SDL_GetTicks();

  timer := SDL_AddTimer(1, TimerCallback, nil);

  closeCallback := nil;
end;

procedure DeinitGraphics;
begin
  SDL_RemoveTimer(timer);
  SDL_FreeSurface(originalSurface);
  SDL_FreeSurface(displaySurface);
  SDL_DestroyTexture(displayTexture);
  SDL_DestroyRenderer(renderer);
  SDL_DestroyWindow(window);
end;

procedure Deinit;
begin
  SDL_Quit;
end;

procedure SetPalette(input : TPalette);
var index : integer;
begin
  for index:=0 to 255 do
   begin
     palette[index].r:=input[index,0] shl 2;
     palette[index].g:=input[index,1] shl 2;
     palette[index].b:=input[index,2] shl 2;
  end;

  SDL_SetPaletteColors(originalSurface^.format^.palette, @palette, 0, 256);
end;

procedure SetCloseCallback(callback : TCloseCallback);
begin
  closeCallback:=callback;
end;

procedure SetSwRendering(enabled : boolean);
begin
  swRendering := enabled;
end;

procedure Render(buffer : array of byte);
var pixels : Pointer;
    pitch : LongInt;
begin
  if (windowResized) then
  begin
    RefreshRendering();
    windowResized := false;
  end;

  SDL_RenderClear(renderer);

  // Actual rendering
  SDL_LockSurface(originalSurface);
  Move(buffer, originalSurface^.pixels^, Sizeof(buffer));
  SDL_UnlockSurface(originalSurface);

  // Blit 8-bit surface to 32-bit surface
  SDL_BlitSurface(originalSurface, nil, displaySurface, nil);

  // Surface to texture
  SDL_LockTexture(displayTexture, nil, @pixels, @pitch);

  SDL_ConvertPixels(displaySurface^.w, displaySurface^.h,
                    displaySurface^.format^.format,
                    displaySurface^.pixels, displaySurface^.pitch,
                    SDL_PIXELFORMAT_RGBA8888,
                    pixels, pitch);

  SDL_UnlockTexture(displayTexture);

  // Render texture to display
  SDL_RenderCopy(renderer, displayTexture, nil, @renderDestRect);
  SDL_RenderPresent(renderer);
end;

procedure WaitRaster;
begin
  lastFrameCount := framecount;
  while(lastFrameCount = framecount) do
  begin
    SDL_Delay(1);
  end;
end;

function UTF8ToCP865(CodePoint: Cardinal): char;
begin
  case CodePoint of
    0..127 : UTF8ToCP865:=chr(CodePoint);

    // Special characters supported by the game, OEM 865 nordic encoding is used
    196 : UTF8ToCP865:=#142; // A with diaeresis
    197 : UTF8ToCP865:=#143; // A with ring above
    198 : UTF8ToCP865:=#146; // AE
    214 : UTF8ToCP865:=#153; // O with diaeresis
    216 : UTF8ToCP865:=#157; // O with stroke
    220 : UTF8ToCP865:=#154; // U with diaeresis
    223 : UTF8ToCP865:=#225; // sharp s

    228 : UTF8ToCP865:=#132; // a with diaeresis
    229 : UTF8ToCP865:=#134; // a with ring above
    230 : UTF8ToCP865:=#145; // ae
    246 : UTF8ToCP865:=#148; // o with diaeresis
    248 : UTF8ToCP865:=#155; // o with stroke
    252 : UTF8ToCP865:=#129; // u with diaeresis

  else UTF8ToCP865:=#0;
  end;
end;

function GetIBMScancode(SDLScancode : TSDL_ScanCode) : char;
var ch2 : char;
begin
  { ignoring those scancodes that were not put into the INT 16h buffer by the INT 09h handler }
  case SDLScancode of
    SDL_SCANCODE_ESCAPE : ch2:=#1;
    SDL_SCANCODE_1 : ch2:=#2;
    SDL_SCANCODE_2 : ch2:=#3;
    SDL_SCANCODE_3 : ch2:=#4;
    SDL_SCANCODE_4 : ch2:=#5;
    SDL_SCANCODE_5 : ch2:=#6;
    SDL_SCANCODE_6 : ch2:=#7;
    SDL_SCANCODE_7 : ch2:=#8;
    SDL_SCANCODE_8 : ch2:=#9;
    SDL_SCANCODE_9 : ch2:=#10;
    SDL_SCANCODE_0 : ch2:=#11;
    SDL_SCANCODE_MINUS : ch2:=#12;
    SDL_SCANCODE_EQUALS : ch2:=#13;
    SDL_SCANCODE_BACKSPACE : ch2:=#14;
    SDL_SCANCODE_TAB : ch2:=#15;

    SDL_SCANCODE_Q : ch2:=#16;
    SDL_SCANCODE_W : ch2:=#17;
    SDL_SCANCODE_E : ch2:=#18;
    SDL_SCANCODE_R : ch2:=#19;
    SDL_SCANCODE_T : ch2:=#20;
    SDL_SCANCODE_Y : ch2:=#21;
    SDL_SCANCODE_U : ch2:=#22;
    SDL_SCANCODE_I : ch2:=#23;
    SDL_SCANCODE_O : ch2:=#24;
    SDL_SCANCODE_P : ch2:=#25;
    SDL_SCANCODE_LEFTBRACKET : ch2:=#26;
    SDL_SCANCODE_RIGHTBRACKET : ch2:=#27;
    SDL_SCANCODE_KP_ENTER, SDL_SCANCODE_RETURN : ch2:=#28;

    SDL_SCANCODE_A : ch2:=#30;
    SDL_SCANCODE_S : ch2:=#31;
    SDL_SCANCODE_D : ch2:=#32;
    SDL_SCANCODE_F : ch2:=#33;
    SDL_SCANCODE_G : ch2:=#34;
    SDL_SCANCODE_H : ch2:=#35;
    SDL_SCANCODE_J : ch2:=#36;
    SDL_SCANCODE_K : ch2:=#37;
    SDL_SCANCODE_L : ch2:=#38;
    SDL_SCANCODE_SEMICOLON : ch2:=#39;
    SDL_SCANCODE_APOSTROPHE : ch2:=#40;
    SDL_SCANCODE_GRAVE : ch2:=#41;
    SDL_SCANCODE_BACKSLASH, SDL_SCANCODE_NONUSHASH : ch2:=#43;

    SDL_SCANCODE_NONUSBACKSLASH : ch2:=#86;
    SDL_SCANCODE_Z : ch2:=#44;
    SDL_SCANCODE_X : ch2:=#45;
    SDL_SCANCODE_C : ch2:=#46;
    SDL_SCANCODE_V : ch2:=#47;
    SDL_SCANCODE_B : ch2:=#48;
    SDL_SCANCODE_N : ch2:=#49;
    SDL_SCANCODE_M : ch2:=#50;
    SDL_SCANCODE_COMMA : ch2:=#51;
    SDL_SCANCODE_PERIOD : ch2:=#52;
    SDL_SCANCODE_KP_DIVIDE, SDL_SCANCODE_SLASH : ch2:=#53;
    SDL_SCANCODE_KP_MULTIPLY : ch2:=#55;

    SDL_SCANCODE_SPACE : ch2:=#57;

    SDL_SCANCODE_F1 : ch2:=#59;
    SDL_SCANCODE_F2 : ch2:=#60;
    SDL_SCANCODE_F3 : ch2:=#61;
    SDL_SCANCODE_F4 : ch2:=#62;
    SDL_SCANCODE_F5 : ch2:=#63;
    SDL_SCANCODE_F6 : ch2:=#64;
    SDL_SCANCODE_F7 : ch2:=#65;
    SDL_SCANCODE_F8 : ch2:=#66;
    SDL_SCANCODE_F9 : ch2:=#67;
    SDL_SCANCODE_F10 : ch2:=#68;

    SDL_SCANCODE_KP_7, SDL_SCANCODE_HOME : ch2:=#71;
    SDL_SCANCODE_KP_8, SDL_SCANCODE_UP : ch2:=#72;
    SDL_SCANCODE_KP_9, SDL_SCANCODE_PAGEUP : ch2:=#73;
    SDL_SCANCODE_KP_MINUS : ch2:=#74;
    SDL_SCANCODE_KP_4, SDL_SCANCODE_LEFT : ch2:=#75;
    SDL_SCANCODE_KP_5 : ch2:=#76;
    SDL_SCANCODE_KP_6, SDL_SCANCODE_RIGHT : ch2:=#77;
    SDL_SCANCODE_KP_PLUS : ch2:=#78;
    SDL_SCANCODE_KP_1, SDL_SCANCODE_END : ch2:=#79;
    SDL_SCANCODE_KP_2, SDL_SCANCODE_DOWN : ch2:=#80;
    SDL_SCANCODE_KP_3, SDL_SCANCODE_PAGEDOWN : ch2:=#81;
    SDL_SCANCODE_KP_0, SDL_SCANCODE_INSERT : ch2:=#82;
    SDL_SCANCODE_KP_PERIOD, SDL_SCANCODE_DELETE : ch2:=#83;
  else
    ch2:=#0;
  end;

  GetIBMScancode:=ch2;
end;

procedure GetDOSKeyCodes(keysym: TSDL_KeySym; var ch1, ch2:char);
var scancode: TSDL_ScanCode;
    keyPressed: TSDL_KeyCode;
    keyMod: UInt16;
begin
  ch1:=#0;
  ch2:=#0;

  scancode := keysym.scancode;
  keyPressed := keysym.sym;
  keyMod := keysym._mod;

  if ((keyMod and KMOD_GUI) > 0) then exit;
  if ((keyMod and KMOD_MODE) > 0) then exit;

  ch2:=GetIBMScancode(scancode);
  if ((keyPressed and SDLK_SCANCODE_MASK)=0) then ch1:=UTF8ToCP865(keyPressed);

  if ((keyMod and KMOD_ALT) > 0) then
    case ch2 of
      #2..#13 : ch2:=chr(ord(ch2) + 118); { 1-0, minus, equals }
      #59..#68 : ch2:=chr(ord(ch2) + 45); { F1-F10 }
      #16..#25, #30..#38, #44..#50, #57 : ; { pass-through for A-Z and Space }
    else
      begin ch1:=#0; ch2:=#0; end;
    end;

  if ((keyMod and KMOD_CTRL) > 0) then
    case ch2 of
      #3 : ch1:=#0; { Ctrl+2 -> #0 }
      #16..#25, #30..#38, #44..#50 : ch1:=chr(ord(ch1) - 96); { Ctrl+A-Z -> #1..#26 }
      #26..#27, #43 : ch1:=chr(ord(ch1) - 64); { Ctrl+brackets/backslash -> #27..#29 }
      #7 : ch1:=#30; { Ctrl+6 -> #30 }
      #12 : ch1:=#31; { Ctrl+minus -> #31 }
      #14 : ch1:=#127; { Ctrl+Backspace -> #127 (DEL) }
      #28 : ch1:=#10; { Ctrl+Enter -> #10 (LF) }

      #71 : ch2:=#119; { Ctrl+Home }
      #73 : ch2:=#132; { Ctrl+PageUp }
      #75 : ch2:=#115; { Ctrl+Left }
      #77 : ch2:=#116; { Ctrl+Right }
      #79 : ch2:=#117; { Ctrl+End }
      #81 : ch2:=#118; { Ctrl+PageDown }

    #1, #57 : ; { pass-through for Esc and Space }
    else
      begin ch1:=#0; ch2:=#0; end;
    end;
end;

function KeyPressed : boolean;
var event : TSDL_Event;
    pressed: boolean;
    ch1, ch2 : char;
begin
  pressed:=false;

  while SDL_PollEvent(@event) = 1 do
  begin
    if ((event.type_= SDL_WINDOWEVENT) and
     (event.window.event = SDL_WINDOWEVENT_RESIZED)) then
    begin
      windowResized := true;
    end;

    if (event.type_= SDL_QUITEV) then
    begin
      if Assigned(closeCallback) then
      begin
        closeCallback;
      end;
    end;

    if event.type_= SDL_KEYDOWN then
    begin
      GetDOSKeyCodes(event.key.keysym,ch1,ch2);

      if (ch2<>#0) then
        begin
          pressed:=true;
          SDL_PushEvent(@event);
          break;
        end;
    end;
  end;
  KeyPressed:=pressed
end;

procedure ToggleFullscreen;
var flags : UInt32;
begin
  windowResized := true;

  fullScreen := not fullScreen;
  if (fullScreen) then flags := SDL_WINDOW_FULLSCREEN_DESKTOP else flags := 0;

  SDL_SetWindowFullscreen(window, flags);
end;

function HandleSDLVersionShortcuts(keysym : TSDL_Keysym) : boolean;
var shortcutHandled : boolean;
begin
  shortcutHandled:=false;
  if ((keysym._mod and KMOD_LALT) > 0) then
    begin
      Case keysym.scancode of
        SDL_SCANCODE_RETURN :
          begin
            toggleFullscreen;
            shortcutHandled:=true;
          end;
        SDL_SCANCODE_R :
          begin
            ResetWindowSize;
            shortcutHandled:=true;
          end;
        SDL_SCANCODE_KP_PLUS, SDL_SCANCODE_EQUALS :
          begin
            windowMultiplier := windowMultiplier + 1;
            ResetWindowSize;
            shortcutHandled:=true;
          end;
        SDL_SCANCODE_KP_MINUS, SDL_SCANCODE_MINUS :
          begin
            if (windowMultiplier > 1) then
            begin
              windowMultiplier := windowMultiplier - 1;
              ResetWindowSize;
              shortcutHandled:=true;
            end;
          end;
        SDL_SCANCODE_A :
          begin
            if (aspect <> aspectRes) then
              aspect := aspectRes
            else
              aspect := 4 / 3;
            ResetWindowSize;
            shortcutHandled:=true;
          end;
      end;
    end;

  HandleSDLVersionShortcuts:=shortcutHandled;
end;

procedure WaitForKeyPress(var ch1, ch2:char);
var event : TSDL_Event;
begin
  while (true) do
  begin
    while SDL_PollEvent(@event) = 1 do
    begin
      if event.type_= SDL_KEYDOWN then
      begin
        // SDL version specific shortcuts
        if (HandleSDLVersionShortcuts(event.key.keysym)) then exit;

        GetDOSKeyCodes(event.key.keysym,ch1,ch2);
        exit;
      end;
    end;
    SDL_Delay(10);
  end;
end;

procedure SetTextInputRect(x, y, w, h : integer);
var rect: TSDL_Rect;
begin
  rect.x:=x;
  rect.y:=y;
  rect.w:=w;
  rect.h:=h;
  SDL_SetTextInputRect(@rect);
end;

procedure StartTextInput;
begin
  SDL_StartTextInput;
end;

procedure StopTextInput;
begin
  SDL_StopTextInput;
end;

procedure GetTextInput(var ch1, ch2 : char);
var event: TSDL_Event;
    keyMod: UInt16;

function GetFirstUTF8CodePoint(const str: UTF8String; var l: Integer): Cardinal;
var b1, b2, b3, b4: Byte;
begin
  if (length(str)=0) then
  begin
    GetFirstUTF8CodePoint := $0;
    l := 0;
    exit;
  end;

  b1:=ord(str[1]);
  if (length(str) >= 2) then b2:=ord(str[2]) else b2:=$0;
  if (length(str) >= 3) then b3:=ord(str[3]) else b3:=$0;
  if (length(str) >= 4) then b4:=ord(str[4]) else b4:=$0;

  if (b1 < $80) then
  begin
    GetFirstUTF8CodePoint := b1;
    l := 1;
  end
  else if ((b1 and $E0) = $C0) then
  begin
    GetFirstUTF8CodePoint := ((b1 and $1F) shl 6) or (b2 and $3F);
    l := 2;
  end
  else if ((b1 and $F0) = $E0) then
  begin
    GetFirstUTF8CodePoint := ((b1 and $0F) shl 12) or ((b2 and $3F) shl 6) or (b3 and $3F);
    l := 3;
  end
  else
  begin
    GetFirstUTF8CodePoint := ((b1 and $07) shl 18) or ((b2 and $3F) shl 12) or ((b3 and $3F) shl 6) or (b4 and $3F);
    l := 4;
  end;
end;

procedure PopTextInputBuffer(var ch1, ch2 : char);
var l : integer;
begin
  ch1:=#0;
  ch2:=#0;

  if (textInputBuffer<>'') then
  begin
    ch1:=UTF8ToCP865(GetFirstUTF8CodePoint(textInputBuffer,l));
    Delete(textInputBuffer,1,l);
  end;
end;

begin
  ch1:=#0;
  ch2:=#0;

  if (textInputBuffer<>'') then PopTextInputBuffer(ch1,ch2)
  else
  if (SDL_PollEvent(@event) = 1) then
  begin
    case event.type_ of

      SDL_TEXTINPUT:
      begin
        textInputBuffer := UTF8String(StrPas(@event.text.text[0]));
        PopTextInputBuffer(ch1,ch2);
      end;

      SDL_KEYDOWN:
      begin
        keyMod := event.key.keysym._mod;

        // SDL version specific shortcuts
        if (HandleSDLVersionShortcuts(event.key.keysym)) then exit;

        case event.key.keysym.sym of
          SDLK_RETURN, SDLK_KP_ENTER: ch1 := #13;
          SDLK_ESCAPE: ch1 := #27;
          SDLK_BACKSPACE: ch1 := #8;
          SDLK_DELETE: ch2 := #83;

          SDLK_LEFT : ch2:=#75;
          SDLK_RIGHT : ch2:=#77;
          SDLK_INSERT : ch2:=#82;
          SDLK_HOME : ch2:=#71;
          SDLK_END : ch2:=#79;

          SDLK_KP_1: if ((keyMod and KMOD_NUM) = 0) then ch2:=#79;
          SDLK_KP_4: if ((keyMod and KMOD_NUM) = 0) then ch2:=#75;
          SDLK_KP_6: if ((keyMod and KMOD_NUM) = 0) then ch2:=#77;
          SDLK_KP_7: if ((keyMod and KMOD_NUM) = 0) then ch2:=#71;
          SDLK_KP_0: if ((keyMod and KMOD_NUM) = 0) then ch2:=#82;
          SDLK_KP_PERIOD: if ((keyMod and KMOD_NUM) = 0) then ch2:=#83;
        end;
      end;

    end;
  end;
end;

procedure Wait(ticks : integer);
begin
  SDL_Delay(Round(ticks * msPerTick));
end;

end.

