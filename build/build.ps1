# Packs Glint.ps1 and the images into one .exe. Needs PowerShell 7 (it brings the C# compiler).
#   -References  folder holding the REAL .NET Framework 4.x mscorlib.dll. Mono's copy has extra methods that Windows lacks.
param([string]$References = "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319", [string]$Out, [string]$Script, [switch]$Test)
$root = Split-Path $PSScriptRoot
if (-not $Out)    { $Out = Join-Path $root 'Glint Solutions.exe' }
if (-not $Script) { $Script = Join-Path $root 'Glint.ps1' }
Add-Type 'public class LoadCompiler {}'
$text = [IO.File]::ReadAllText($Script)
# The helper class is compiled in here, so the app never has to run a compiler on someone's PC.
$native = [regex]::Match($text, "(?s)Add-Type -TypeDefinition @'\r?\n(.*?)\r?\n'@").Groups[1].Value
if (-not $native) { throw 'Could not find the helper class in the script.' }
$parse = [Microsoft.CodeAnalysis.CSharp.CSharpParseOptions]::new([Microsoft.CodeAnalysis.CSharp.LanguageVersion]::CSharp5)
if ($Test) { $parse = $parse.WithPreprocessorSymbols([string[]]@('TEST')) }
$trees = [Collections.Generic.List[Microsoft.CodeAnalysis.SyntaxTree]]::new()
foreach ($code in [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Launcher.cs')), $native) { $trees.Add([Microsoft.CodeAnalysis.CSharp.CSharpSyntaxTree]::ParseText($code, $parse)) }
$refs = [Collections.Generic.List[Microsoft.CodeAnalysis.MetadataReference]]::new()
$files = if ($Test) { (Get-ChildItem $References -Filter *.dll).FullName } else { Join-Path $References 'mscorlib.dll' }
foreach ($f in $files) { $refs.Add([Microsoft.CodeAnalysis.MetadataReference]::CreateFromFile($f)) }
$options = [Microsoft.CodeAnalysis.CSharp.CSharpCompilationOptions]::new([Microsoft.CodeAnalysis.OutputKind]::WindowsApplication).WithOptimizationLevel([Microsoft.CodeAnalysis.OptimizationLevel]::Release).WithPlatform([Microsoft.CodeAnalysis.Platform]::X64)
$name = if ($Test) { 'pwsh' } else { 'GlintSolutions' }
$compile = [Microsoft.CodeAnalysis.CSharp.CSharpCompilation]::Create($name, $trees, $refs, $options)
$res = [Collections.Generic.List[Microsoft.CodeAnalysis.ResourceDescription]]::new()
$items = @{ 'Glint.ps1' = $Script; 'logo.png' = (Join-Path $root 'assets/logo.png'); 'icon.png' = (Join-Path $root 'assets/icon.png') }
foreach ($k in $items.Keys) {
    $bytes = [IO.File]::ReadAllBytes($items[$k])
    $res.Add([Microsoft.CodeAnalysis.ResourceDescription]::new($k, [Func[IO.Stream]]({ [IO.MemoryStream]::new($bytes) }.GetNewClosure()), $true))
}
$win32 = $compile.CreateDefaultWin32Resources($true, $false, [IO.File]::OpenRead((Join-Path $PSScriptRoot 'app.manifest')), [IO.File]::OpenRead((Join-Path $root 'assets/glint.ico')))
$file = [IO.File]::Create($Out)
$result = $compile.Emit($file, $null, $null, $win32, $res)
$file.Close()
$result.Diagnostics | Where-Object { $_.Severity -ge 2 } | Select-Object -First 10 | ForEach-Object { $_.ToString() }
if (-not $result.Success) { Remove-Item $Out; throw 'Build failed.' }
"Built $Out ($([Math]::Round((Get-Item $Out).Length / 1KB)) KB)"
