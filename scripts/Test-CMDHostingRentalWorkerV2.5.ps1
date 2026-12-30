#requires -Version 5.1
param([string]$WorkerPath=(Join-Path $PSScriptRoot 'CMDHostingRentalWorkerV2.5.ps1'))
$ErrorActionPreference='Stop'
$tokens=$null;$errors=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile($WorkerPath,[ref]$tokens,[ref]$errors)
if(@($errors).Count){throw "Worker parse failed: $($errors | Out-String)"}
$fn=$ast.Find({param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-ArkMemoryPolicy'},$true)
if(!$fn){throw 'Memory policy function missing.'}
# Load only the pure function, not the agent, API, scheduler or installer.
. ([scriptblock]::Create($fn.Extent.Text))
$cases=@(
 @{n='Current host: prepare only';total=15.8;free=6.1;required=32;prepare=$true;start=$false},
 @{n='Low free memory';total=16;free=3.9;required=32;prepare=$false;start=$false},
 @{n='Low total memory';total=8;free=6;required=32;prepare=$false;start=$false},
 @{n='32 GB host, other apps consuming RAM';total=32;free=20;required=32;prepare=$true;start=$false},
 @{n='32 GB host, enough free RAM';total=32;free=26;required=32;prepare=$true;start=$true},
 @{n='Higher cloud limit preserved';total=32;free=28;required=48;prepare=$true;start=$false},
 @{n='Higher cloud limit satisfied';total=48;free=30;required=48;prepare=$true;start=$true}
)
foreach($case in $cases){
 $r=Get-ArkMemoryPolicy $case.total $case.free $case.required
 if($r.canPrepare -ne $case.prepare -or $r.canStart -ne $case.start){throw "Unexpected policy: $($case.n)"}
 Write-Host "PASS $($case.n)"
}
$failedClosed=$false
try{[void](Get-ArkMemoryPolicy 16 17 32)}catch{$failedClosed=$true}
if(!$failedClosed){throw 'Invalid memory telemetry accepted.'}
Write-Host 'PASS invalid telemetry; all tests passed.'
