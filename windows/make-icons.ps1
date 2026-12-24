# Regenerate the two multi-resolution icons using only Windows GDI+.
using namespace System.Drawing
using namespace System.Drawing.Drawing2D
using namespace System.IO
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
function New-CupIcon([bool]$hot, [string]$target) {
    $sizes = @(16,20,24,32,40,48,64,128,256)
    $stream = [MemoryStream]::new()
    $writer = [BinaryWriter]::new($stream)
    $writer.Write([uint16]0)
    $writer.Write([uint16]1)
    $writer.Write([uint16]$sizes.Count)
    $offset = 6 + 16 * $sizes.Count
    $payload = [MemoryStream]::new()
    foreach ($size in $sizes) {
        $bitmap = [Bitmap]::new($size,$size)
        $g = [Graphics]::FromImage($bitmap)
        $g.SmoothingMode = [SmoothingMode]::AntiAlias
        $g.ScaleTransform($size / 100.0,$size / 100.0)
        $bg = [GraphicsPath]::new()
        $bg.AddArc(1,1,46,46,180,90)
        $bg.AddArc(53,1,46,46,270,90)
        $bg.AddArc(53,53,46,46,0,90)
        $bg.AddArc(1,53,46,46,90,90)
        $bg.CloseFigure()
        $top = if ($hot) {'#FFB55C'} else {'#80848E'}
        $bottom = if ($hot) {'#DF5C10'} else {'#424651'}
        $gradient = [LinearGradientBrush]::new([Rectangle]::new(0,0,100,100),[ColorTranslator]::FromHtml($top),[ColorTranslator]::FromHtml($bottom),70.0)
        $g.FillPath($gradient,$bg)
        $pen = [Pen]::new([Color]::White,5.6)
        $pen.StartCap = $pen.EndCap = [LineCap]::Round
        $pen.LineJoin = [LineJoin]::Round
        if ($hot) {
            foreach ($x in @(32,46,60)) { $g.DrawBezier($pen,$x,30,($x+7),22,($x-5),21,($x+1),13) }
        } else { $g.TranslateTransform(0,-8) }
        $g.DrawBezier($pen,69,42,91,37,87,63,67,61)
        $cup = [GraphicsPath]::new()
        $cup.AddLine(20,40,70,40)
        $cup.AddBezier(70,40,70,66,63,72,45,72)
        $cup.AddBezier(45,72,27,72,20,66,20,40)
        $cup.CloseFigure()
        if ($hot) { $g.FillPath([Brushes]::White,$cup) }
        $g.DrawPath($pen,$cup)
        $g.DrawLine($pen,17,83,75,83)
        $png = [MemoryStream]::new()
        $bitmap.Save($png,[Imaging.ImageFormat]::Png)
        $writer.Write([byte]($size % 256))
        $writer.Write([byte]($size % 256))
        $writer.Write([uint16]0)
        $writer.Write([uint16]1)
        $writer.Write([uint16]32)
        $writer.Write([uint32]$png.Length)
        $writer.Write([uint32]$offset)
        $png.WriteTo($payload)
        $offset += $png.Length
        foreach ($item in @($g,$bitmap,$png,$pen,$cup,$gradient,$bg)) { $item.Dispose() }
    }
    $payload.WriteTo($stream)
    [File]::WriteAllBytes((Join-Path $PSScriptRoot "Xingzhe\$target.ico"),$stream.ToArray())
    $writer.Dispose()
    $stream.Dispose()
    $payload.Dispose()
}
New-CupIcon $true 'Cup'
New-CupIcon $false 'Idle'
