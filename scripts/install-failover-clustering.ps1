#Requires -RunAsAdministrator

# Installeert de Failover Clustering-feature op de clusternodes (deel 2).
# Kan veilig opnieuw uitgevoerd worden: slaat de installatie over als de
# feature al aanwezig is.

$ErrorActionPreference = "Stop"

if ($env:COMPUTERNAME -notin @("server2", "server3")) {
    throw "Dit script is bedoeld voor de clusternodes server2 en server3."
}

$Feature = Get-WindowsFeature -Name Failover-Clustering

if ($Feature.Installed) {
    Write-Output "Failover Clustering is al geinstalleerd op $env:COMPUTERNAME."
}
else {
    Write-Output "Failover Clustering installeren op $env:COMPUTERNAME..."

    $Result = Install-WindowsFeature `
        -Name Failover-Clustering `
        -IncludeManagementTools

    if (-not $Result.Success) {
        throw "Installatie van Failover Clustering mislukt: $($Result.ExitCode)"
    }

    if ($Result.RestartNeeded -eq "Yes") {
        Write-Warning "Herstart nodig: voer 'vagrant reload $env:COMPUTERNAME' uit."
    }

    Write-Output "Failover Clustering geinstalleerd op $env:COMPUTERNAME."
}

# Controle: de FailoverClusters-module moet beschikbaar zijn.
if (-not (Get-Module -ListAvailable -Name FailoverClusters)) {
    throw "PowerShell-module FailoverClusters niet gevonden."
}

Write-Output "PowerShell-module FailoverClusters beschikbaar."
