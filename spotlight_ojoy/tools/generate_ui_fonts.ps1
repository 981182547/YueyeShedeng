param([string]$Python = 'python', [switch]$UiOnly)
$ErrorActionPreference = 'Stop'
$project = Split-Path -Parent $PSScriptRoot
Push-Location $project
try {
@'
from pathlib import Path
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont
p=Path('design/NotoSansSC-Medium.ttf')
if not p.exists():
    f=TTFont('design/NotoSansSC.ttf')
    instantiateVariableFont(f,{'wght':500},inplace=True)
    f.save(p)
text=Path('main/ui/ui.cc').read_text(encoding='utf-8-sig')
Path('design/ui-glyphs.txt').write_text(''.join(sorted({c for c in text if ord(c)>126})),encoding='utf-8')
'@ | & $Python -
  if ($LASTEXITCODE -ne 0) { throw 'Font instantiation failed' }
  if (!$UiOnly) {
    & npx.cmd --yes lv_font_conv@1.5.3 --font design/NotoSansSC-Medium.ttf --size 20 --bpp 2 --range '0x20-0x7e,0xb0,0xb7,0x2000-0x206f,0x3000-0x303f,0x4e00-0x9fff,0xf900-0xfaff,0xff00-0xffef' --format lvgl --no-compress --no-kerning --lv-font-name sp_cn_20 -o main/ui/sp_cn_20.c
    if ($LASTEXITCODE -ne 0) { throw '20px font generation failed' }
  }
  & npx.cmd --yes lv_font_conv@1.5.3 --font design/NotoSansSC-Medium.ttf --size 68 --bpp 4 --range '0x25,0x2b,0x2d-0x2e,0x30-0x39,0xb0' --format lvgl --no-compress --no-kerning --lv-font-name sp_digits -o main/ui/sp_digits.c
  if ($LASTEXITCODE -ne 0) { throw 'Digits font generation failed' }
  $glyphs = [System.IO.File]::ReadAllText((Join-Path $project 'design/ui-glyphs.txt'))
  & npx.cmd --yes lv_font_conv@1.5.3 --font design/NotoSansSC-Medium.ttf --size 26 --bpp 4 --range '0x20-0x7e' --symbols $glyphs --format lvgl --no-compress --no-kerning --lv-font-name sp_cn_26 -o main/ui/sp_cn_26.c
  if ($LASTEXITCODE -ne 0) { throw '26px font generation failed' }
@'
from pathlib import Path
p=Path('main/ui/sp_cn_20.c')
s=p.read_text(encoding='utf-8')
guard='#if !LV_FONT_FMT_TXT_LARGE\n#error "sp_cn_20 requires CONFIG_LV_FONT_FMT_TXT_LARGE=y"\n#endif\n'
if guard not in s:
    s=s.replace('#ifndef SP_CN_20',guard+'\n#ifndef SP_CN_20',1)
    p.write_text(s,encoding='utf-8')
'@ | & $Python -
  if ($LASTEXITCODE -ne 0) { throw 'Font size guard failed' }
} finally { Pop-Location }
