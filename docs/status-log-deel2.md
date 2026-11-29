# Status log — Deel 2

Bijgehouden tijdens deel 2: datum, uitgevoerde werkzaamheden, problemen, oplossingen en testresultaten.

## 2026-11-26 — Planning en voorbereiding

### Aanpak

- Gekozen voor een Always On Availability Group (AG) i.p.v. een Failover Cluster Instance (FCI):
  - Geen gedeelde opslag nodig.
  - Databank staat op beide nodes en je kan via SSMS op beide nodes inloggen, zoals gevraagd in de demo.
- Nog na te vragen bij de lector.
- Clusternodes: server2 en server3.
- Gereserveerde adressen:
  - `ws26-cluster`: `192.168.26.40`
  - `sql-listener`: `192.168.26.41`
- Quorum via file share witness op server1.

### Snapshot

- Snapshot genomen van de werkende omgeving uit deel 1:

```powershell
vagrant snapshot save deel1-af
```

### Firewall

- Vastgesteld dat `configure-firewall.ps1` (`run: "always"`) bij elke `vagrant up` alle onbekende inkomende regels uitschakelt. Manueel toegevoegde regels zouden dus verdwijnen na een herstart.
- Regels voor deel 2 daarom in het script zelf toegevoegd:
  - server1: TCP 443 (HTTPS)
  - server2 en server3: TCP 1433 (SQL), TCP 5022 (AG-endpoint), TCP/UDP 3343 en TCP 445 (cluster), TCP 135 en RPC dynamisch
- `vagrant up` succesvol.
- Regels gecontroleerd op server2 en server3:

```powershell
vagrant winrm server2 -c 'Get-NetFirewallRule -Name WS2-Managed-SQL*, WS2-Managed-Cluster* | Select-Object Name, Enabled, Profile'
```

- Resultaat: op beide servers zes regels actief (`Enabled: True`).

### RAM

- Tijdens de opname van demo 1 liep alles al traag op mijn laptop (16 GB RAM). Voor deel 2 komt er SQL Server bij op twee nodes, dus eerst het geheugen bekeken.
- server2, server3 en client naar 3 GB gezet: laptop liep volledig vast.
- server2 en server3 naar 2,5 GB: al 85 % geheugengebruik met alleen de drie servers aan.
- Alles terug naar 2 GB: 93 % met alle vier aan.
- Verbruik per VM gemeten:

```powershell
vagrant winrm server1 -c 'Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory | Select-Object AvailableMBytes, CommittedBytes'
```

- Resultaat (committed): server1 1132 MB, server2 928 MB, server3 954 MB, client 993 MB.
- server1 verlaagd naar 1536 MB. server2, server3 en client blijven op 2048 MB omdat SQL Server en SSMS nog extra geheugen nodig hebben.
- SQL Server krijgt na installatie een max server memory van 768 MB.
- Client alleen opstarten wanneer nodig (SSMS, browser, demo).
- Na `vagrant reload server1` gecontroleerd of AD nog werkt met 1536 MB:

```powershell
vagrant winrm server1 -c 'Get-ADDomain | Select-Object Name, DomainMode'
```

- Resultaat: `WS26-JD`, `Windows2025Domain`. AD werkt nog.

### Nog te doen

- Volgende stap: Failover Clustering installeren op server2 en server3.

***

## 2026-11-27 — Failover Clustering

- Feature geïnstalleerd op server2 en server3:

```powershell
vagrant winrm server2 -c 'Install-WindowsFeature Failover-Clustering -IncludeManagementTools'
```

- Resultaat: `Success: True`, `Restart Needed: No` op beide servers.
- Geautomatiseerd in `scripts/install-failover-clustering.ps1` en als provisioner toegevoegd aan de Vagrantfile (`server2-failover-clustering` en `server3-failover-clustering`), na de domeinjoin.
- Script slaat de installatie over als de feature al aanwezig is.

### Cluster valideren

- Uitgevoerd als `j.doe.adm` via SSH met wachtwoord (via `vagrant winrm` werkt het niet: lokale gebruiker en double hop naar server3).

```powershell
Test-Cluster -Node server2, server3
```

- Resultaat: `ClusterConditionallyApproved`.
  - `Validate IP Configuration` failure: beide nodes hebben `10.0.2.15` op de NAT-interface. Bevestigd door de tekst uit het HTML-rapport te halen (geen browser op Server Core).
  - `Validate Network Communication` warning: maar één netwerkpad tussen de nodes.
  - Geen opslagtests, normaal want een AG gebruikt geen gedeelde schijven.

### Cluster aanmaken

- Eerste poging mislukt:

```powershell
New-Cluster -Name ws26-cluster -Node server2, server3 -StaticAddress 192.168.26.40 -NoStorage -IgnoreNetwork 10.0.2.0/24
```

- Fout: `no appropriate ClusterandClient network was found`. Netwerken zonder default gateway krijgen enkel de rol `Cluster`. Het host-only netwerk heeft geen gateway en NAT was uitgesloten, dus er was geen netwerk voor het cluster-IP.
- Opgelost met een tijdelijke default route op het host-only netwerk van beide nodes (`-RouteMetric 9999` zodat NAT de echte route blijft, `-PolicyStore ActiveStore` zodat de route niet bewaard wordt):

```powershell
New-NetRoute -DestinationPrefix 0.0.0.0/0 -InterfaceIndex $If -NextHop 192.168.26.1 -RouteMetric 9999 -PolicyStore ActiveStore
```

- Daarna `New-Cluster` opnieuw uitgevoerd: gelukt. Route daarna weer verwijderd.
- Probleem: door de tijdelijke route werd NAT toch opgenomen in het cluster:
  - NAT-netwerk had rol `ClusterAndClient`
  - Extra resources `Cluster IP Address 10.0.2.0` (Failed) en `Cluster IP Address fd17:...` (IPv6 van NAT)
- Opgekuist:

```powershell
(Get-ClusterNetwork 'Cluster Network 1').Name = 'NAT'
(Get-ClusterNetwork 'Cluster Network 2').Name = 'Lab'
Set-ClusterResourceDependency -Resource 'Cluster Name' -Dependency '[Cluster IP Address]'
Remove-ClusterResource 'Cluster IP Address 10.0.2.0' -Force
Remove-ClusterResource 'Cluster IP Address fd17:625c:f037:2::' -Force
(Get-ClusterNetwork NAT).Role = 'None'
```

- Resultaat:
  - server2 en server3 `Up`
  - `Lab` (192.168.26.0) `ClusterAndClient`, `NAT` `None`
  - Enkel `Cluster IP Address` en `Cluster Name` online, `Cluster Name` hangt enkel af van `192.168.26.40`
  - `ws26-cluster.WS26-JD.hogent` → `192.168.26.40`, geen AAAA-record

### Quorum

- Met twee nodes geen meerderheid meer als er één uitvalt, dus file share witness op server1 als derde stem.
- Share aangemaakt vanaf server2 via `Invoke-Command`, met share- en NTFS-rechten voor het clusteraccount `ws26-cluster$`:

```powershell
Invoke-Command -ComputerName server1 -ScriptBlock {
    New-Item C:\ClusterWitness -ItemType Directory -Force | Out-Null
    New-SmbShare -Name ClusterWitness -Path C:\ClusterWitness -FullAccess 'WS26-JD\ws26-cluster$', 'WS26-JD\Domain Admins'
    icacls C:\ClusterWitness /grant 'WS26-JD\ws26-cluster$:(OI)(CI)F'
}
Set-ClusterQuorum -FileShareWitness \\server1\ClusterWitness
```

- Resultaat: `File Share Witness` online, QuorumType `Majority`, beide nodes `NodeWeight 1` (samen met de witness drie stemmen).
- Status: fase 2 (cluster) afgerond.

### SQL Server 2025 installeren

- ISO `SQLServer2025-x64-ENU.iso` in `iso/` in de projectmap gezet (`*.iso` staat al in `.gitignore`).
- ISO lokaal gekopieerd naar `C:\install` op server2 en server3, omdat `C:\vagrant` niet zeker bereikbaar is voor een domeingebruiker via SSH.
- Serviceaccount `svc-sql` aangemaakt in `OU=Beheer` (gewone domeingebruiker, wachtwoord verloopt niet). Beide instances draaien onder dit account zodat de AG-endpoints elkaar vertrouwen.
- Installatie via `scripts/sql/ConfigurationFile.ini` omdat `WS26-JD\Domain Admins` een spatie bevat. Wachtwoorden op de command line, niet in het bestand:

```powershell
$Drive = (Mount-DiskImage C:\install\SQLServer2025-x64-ENU.iso -PassThru | Get-Volume).DriveLetter
& "$($Drive):\setup.exe" /ConfigurationFile=C:\install\ConfigurationFile.ini /IACCEPTSQLSERVERLICENSETERMS /SQLSVCPASSWORD='...' /AGTSVCPASSWORD='...' /SAPWD='...'
```

- Instellingen: default instance, alleen database-engine, Mixed Mode (`sa`), Domain Admins als sysadmin, TCP aan, max memory 768 MB.
- server2: geslaagd (exitcode 0, `Final result: Passed`, editie Evaluation, ±13 minuten). `MSSQLSERVER` en `SQLSERVERAGENT` running, poort 1433 bereikbaar.

***

## 2026-11-28 — SQL Server op server3

- `ConfigurationFile.ini` vanuit de repo naar `C:\install` op server3 gekopieerd met `vagrant winrm`.
- Zelfde installatiecommando als op server2, met hetzelfde `sa`-wachtwoord (nodig om na een failover via de listener met `sa` te kunnen inloggen).
- Resultaat: exitcode 0, `MSSQLSERVER` en `SQLSERVERAGENT` running, poort 1433 bereikbaar.

### Always On aanzetten

- PowerShell-module `SqlServer` (22.4.5.1) geïnstalleerd op beide nodes via de PowerShell Gallery (TLS 1.2 + NuGet).
- server3: `Enable-SqlAlwaysOn -ServerInstance server3 -Force` lokaal in de SSH-sessie → `HadrEnabled = 1`.
- server2: zelfde cmdlet via `Invoke-Command` vanaf server3 → `FileNotFoundException`. Daarna startte SQL Server niet meer.
- Ook lokaal op server2 gaf het cmdlet dezelfde fout.

### Probleem: SQL Server start niet meer op server2

- Application log: `initerrlog: Could not open error log file ''`, exitcode 254. Het pad naar het ERRORLOG was leeg.
- Oorzaak: het mislukte `Enable-SqlAlwaysOn` had registersleutels verwijderd zonder ze opnieuw aan te maken. Vergeleken met server3 ontbraken op server2:
  - `MSSQLServer\Parameters` (opstartparameters `-d`, `-e`, `-l`)
  - `MSSQLServer\HADR` (`HADR_Enabled`)
  - `SQLServerAgent`
- `master.mdf` bestond nog, de databankbestanden waren dus in orde.
- Opgelost:
  - `Parameters` en `HADR` manueel opnieuw aangemaakt met dezelfde waarden als op server3. Always On zo aangezet via `HADR_Enabled = 1` zonder het cmdlet.
  - `SQLServerAgent` gekopieerd van server3 met `reg export` / `reg import`.
  - SQL Agent startte daarna nog niet: de geïmporteerde sleutel miste de rechten voor `NT SERVICE\MSSQLSERVER` en `NT SERVICE\SQLSERVERAGENT`. Rechten van de drie sleutels gekopieerd van server3 via SDDL:

```powershell
$Acl = Get-Acl $Key
$Acl.SetSecurityDescriptorSddlForm($Sddl, 'Access')
Set-Acl -Path $Key -AclObject $Acl
```

- Resultaat: `MSSQLSERVER` en `SQLSERVERAGENT` running op server2, `HadrEnabled = 1` op beide nodes.
- Na `vagrant reload server2`: SQL startte automatisch, maar pas ±2 minuten na het opstarten (eerste controle was te vroeg).
- Wel elke minuut een melding `UpdateUptimeRegKey: Operating system error 5 (Access is denied.)`. Ook de rechten op de sleutel `MSSQLServer` waren aangetast (`NT SERVICE\MSSQLSERVER` ontbrak).
- Rechten van de volledige `MSSQLServer`-boom (23 sleutels) vergeleken met server3 en waar nodig gekopieerd. Aangepast: `MSSQLServer` en `SuperSocketNetLib`. `Tcp\IP10` bestaat alleen op server3 (sleutels per IP-adres, verschilt per machine), dus genegeerd.
- Na herstart van SQL geen 17053-meldingen meer.
- Les: `Enable-SqlAlwaysOn` niet via `Invoke-Command` gebruiken. Bij problemen kan `HADR_Enabled` ook rechtstreeks in het register gezet worden.

***

### Availability Group: databank en endpoints

- Snapshot `fase3-sql` genomen van server1, server2 en server3.
- `hogent_db` aangemaakt op server2, recovery model `FULL`, full backup naar `NUL` (nodig voor een AG, bestand zelf niet nodig door automatic seeding).
- Endpoint `Hadr_endpoint` (TCP 5022, Windows-authenticatie, AES) op beide nodes, met login en `CONNECT` voor `WS26-JD\svc-sql`. Poort 5022 op server3 bereikbaar vanaf server2.

### Probleem: AG aanmaken mislukt (Msg 35220)

- `CREATE AVAILABILITY GROUP` op server2: *replica manager is waiting for the host computer to start a WSFC cluster and join it*.
- `Get-ClusterNode` op server2: *The cluster service is not running*. Volgens server3: server2 `Down`.
- Clusterlog op server2:
  - 1653: server2 kan niet communiceren met de andere node
  - 1573: witness niet bereikbaar
  - 1561: server2 heeft niet de laatste clusterconfiguratie
- **Oorzaak 1, firewall:** bij de installatie van Failover Clustering worden de ingebouwde regels `FailoverClust*` aangezet. `configure-firewall.ps1` (`run: "always"`) schakelde ze bij elke `vagrant up`/`reload` uit. Mijn eigen regels hebben een interface- en subnetfilter, maar intern clusterverkeer komt binnen via de virtuele adapter *Microsoft Failover Cluster Virtual Adapter* (169.254.x.x) en werd dus geblokkeerd. Alle 17 regels stonden op `Enabled: False`.
- Script aangepast: ingebouwde regels `FailoverClust*` op server2 en server3 aanzetten en toevoegen aan `$DesiredNames`, zonder extra filter. Daarna `Restart-Service ClusSvc` op server2: beide nodes `Up` (geen `Start-ClusterNode -FQ` nodig, server3 had de nieuwste configuratie).
- Dit verklaart ook het eerdere probleem met `Enable-SqlAlwaysOn`: server2 zat toen al niet meer in het cluster.
- SQL op server2 bleef daarna wachten (*Waiting for local WSFC service to start*), ook na het herstellen van alle registerwaarden (o.a. `LoginMode = 2` ontbrak, waardoor `sa` niet werkte).
- server2 teruggezet naar snapshot `fase2-cluster` en SQL opnieuw geïnstalleerd. Always On deze keer aangezet door enkel `HADR_Enabled = 1` te zetten in het register (geen cmdlet). Zelfde probleem: `sys.dm_hadr_cluster` bleef leeg.
- `GetNodeClusterState` (clusapi.dll) gaf op beide nodes `19` (running), dus het cluster zelf was in orde.
- **Oorzaak 2, clusterrechten:** `Get-ClusterAccess` bevatte een lokale groep van server3 (`SERVER3\SQLServerHA...`). De SQL-setup op server3 gaf zo de SQL-service toegang tot het cluster. Op server2 gebeurde dat niet, want server2 zat bij de installatie niet in het cluster.
- Opgelost:

```powershell
Grant-ClusterAccess -User 'NT SERVICE\MSSQLSERVER' -Full
```

- Service-SID is op elke machine dezelfde, dus dit geldt voor beide nodes. Na herstart van SQL: `ws26-cluster`, `NORMAL_QUORUM` op server2.

***

### Availability Group aangemaakt

- Ook met `Grant-ClusterAccess` voor `NT SERVICE\MSSQLSERVER` nog fout 35222 bij `CREATE AVAILABILITY GROUP` (*does not have permissions to access the WSFC cluster*).
- `Enable-SqlAlwaysOn` maakt een lokale groep `SQLServerHADRUser$MSSQLSERVER` met `NT SERVICE\MSSQLSERVER` en geeft die groep rechten op het cluster. Op server2 was dat stap overgeslagen omdat ik enkel `HADR_Enabled` in het register had gezet.
- Snapshot `fase4-voor-enable` van server2, daarna lokaal op server2 (nu wel in het cluster):

```powershell
Disable-SqlAlwaysOn -ServerInstance server2 -Force
Enable-SqlAlwaysOn -ServerInstance server2 -Force
```

- Resultaat: groep `SERVER2\SQLServerHADRUser$MSSQLSERVER` met `Full` in `Get-ClusterAccess`.
- AG `ws26-ag` aangemaakt op server2 (synchronous commit, automatic failover, automatic seeding, leesbare secundaire) en server3 laten aansluiten met `JOIN` + `GRANT CREATE ANY DATABASE`.
- Resultaat:
  - server2 `PRIMARY`, server3 `SECONDARY`, beide `CONNECTED`, `SYNCHRONIZED`, `HEALTHY`
  - `hogent_db` op server3 `ONLINE` (automatic seeding)
  - Clustergroep `ws26-ag` online op server2

***

### Listener

- Clusteraccount `ws26-cluster$` rechten gegeven op `OU=Servers` om het computerobject van de listener aan te maken:

```powershell
dsacls 'OU=Servers,DC=WS26-JD,DC=hogent' /G 'WS26-JD\ws26-cluster$:CC;computer'
dsacls 'OU=Servers,DC=WS26-JD,DC=hogent' /G 'WS26-JD\ws26-cluster$:RP'
```

- Listener toegevoegd op server2:

```sql
ALTER AVAILABILITY GROUP [ws26-ag]
ADD LISTENER N'sql-listener' (WITH IP ((N'192.168.26.41', N'255.255.255.0')), PORT = 1433);
```

- Resultaat:
  - Resources `ws26-ag`, `ws26-ag_192.168.26.41` en `ws26-ag_sql-listener` online
  - DNS-record `sql-listener.WS26-JD.hogent` → `192.168.26.41` automatisch aangemaakt
  - Poort 1433 op de listener bereikbaar
- Eerste `Invoke-Sqlcmd` naar `sql-listener` gaf een pre-login time-out. Bij een nieuwe poging (time-out 60 s) wel verbonden met `server2`, via naam, via IP en met `-Encrypt Optional`. Tijdelijke traagheid na de herstart van SQL.
- Test vanaf server3 via `Invoke-Command` gaf `Login failed for user 'NT AUTHORITY\ANONYMOUS LOGON'`: double hop (de sessie op server3 kan mijn inloggegevens niet doorgeven aan een derde server). Geen probleem van de listener.

***

### Manuele failover

- Failover naar server3 (uitgevoerd op de secundaire node):

```sql
ALTER AVAILABILITY GROUP [ws26-ag] FAILOVER;
```

- Resultaat: `sql-listener` → `server3`, server3 `PRIMARY`, server2 `SECONDARY`, beide `SYNCHRONIZED`/`HEALTHY`, clustergroep `ws26-ag` op server3.
- Terug naar server2: `sql-listener` → `server2`.
- Overbodige directe clusterrechten voor `NT SERVICE\MSSQLSERVER` weer verwijderd met `Remove-ClusterAccess`. De groepen `SQLServerHADRUser$MSSQLSERVER` op beide nodes volstaan. Listener werkt nog.
- Status: fase 4 (Availability Group + listener) afgerond.

***

## 2026-11-28 — Blazor-app via HTTPS op server1

### Voorbereiding

- App (`testapp-iis`) gebruikt `net6.0` en `EnsureCreated` (Entity Framework): maakt bij de eerste start zelf de tabellen aan in een lege databank.
- `config.windows.halt_timeout = 300` toegevoegd aan de Vagrantfile: SQL en de clusterservice hadden meer dan 60 seconden nodig, waardoor Vagrant server2 en server3 hard uitzette.
- Snapshot `fase4-ag` van server1, server2 en server3.

### Hosting Bundle

- ASP.NET Core 6.0.36 Hosting Bundle gedownload en stil geïnstalleerd op server1:

```powershell
Invoke-WebRequest https://builds.dotnet.microsoft.com/dotnet/aspnetcore/Runtime/6.0.36/dotnet-hosting-6.0.36-win.exe -OutFile C:\install\dotnet-hosting-6.0.36-win.exe -UseBasicParsing
Start-Process C:\install\dotnet-hosting-6.0.36-win.exe -ArgumentList /install, /quiet, /norestart -Wait
net stop was /y; net start w3svc
```

- Resultaat: `AspNetCoreModuleV2` geladen in IIS, runtimes `Microsoft.AspNetCore.App 6.0.36` en `Microsoft.NETCore.App 6.0.36`.

### Certificaat

- Template `WebServer` gaf enkel Administrator en SERVER3$ `Enroll`. Bij een aanvraag voor `Cert:\LocalMachine\My` meldt server1 zich aan als `SERVER1$`, dus `RP` en `Enroll` toegevoegd met `dsacls`.
- Certificaat aangevraagd:

```powershell
Get-Certificate -Template WebServer -SubjectName 'CN=intranet.WS26-JD.hogent' -DnsName 'intranet.WS26-JD.hogent', 'server1.WS26-JD.hogent' -CertStoreLocation Cert:\LocalMachine\My
```

- Resultaat: `Issued` door `WS26-JD-Root-CA`, geldig tot 27/11/2028.

### IIS-site

- App gekopieerd naar `C:\inetpub\hogent-app`.
- Connection string in `appsettings.json` aangepast naar de listener:
  `Server=tcp:sql-listener.WS26-JD.hogent,1433;Database=hogent_db;Trusted_Connection=True;MultipleActiveResultSets=true;MultiSubnetFailover=True;TrustServerCertificate=True;Connect Timeout=30`
- App pool `hogent-app` (No Managed Code) en site `hogent-app` met HTTPS-binding `*:443:intranet.WS26-JD.hogent`, SNI, certificaat gekoppeld via thumbprint. Default Web Site (Hello World op poort 80) blijft bestaan.

### Databanktoegang

- App draait onder ApplicationPoolIdentity en meldt zich bij SQL aan als `WS26-JD\SERVER1$`.
- Login `WS26-JD\SERVER1$` op server2 én server3 (logins worden niet gerepliceerd door een AG). Gebruiker in `hogent_db` enkel via de listener aangemaakt; staat door de AG ook op server3.
- Tijdelijk `db_owner` zodat `EnsureCreated` de tabellen kan aanmaken.

### Eerste start

- `Invoke-WebRequest https://intranet.WS26-JD.hogent` op server1: `200`, Blazor-pagina geladen, certificaat vertrouwd.
- 7 tabellen (`AspNet*` van ASP.NET Identity) aangemaakt in `hogent_db`, zichtbaar op server2 en server3.

- Rechten van `SERVER1$` daarna teruggezet naar `db_datareader` + `db_datawriter` (least privilege, tabellen bestaan al). App na herstart van de app pool nog steeds `200`.
- Stdout-logging in `web.config` terug uitgezet.

***

### Test vanaf de client

- Ingelogd op de client als `WS26-JD\j.doe.adm`.
- `https://intranet.WS26-JD.hogent` in Edge: Blazor-app laadt, slotje zonder certificaatwaarschuwing (DNS, certificaat van de domein-CA en CA-vertrouwen via GPO werken samen).
- SSMS 22 geïnstalleerd met de bootstrapper:

```powershell
Invoke-WebRequest https://aka.ms/ssms/22/release/vs_SSMS.exe -OutFile C:\install\vs_SSMS.exe -UseBasicParsing
Start-Process C:\install\vs_SSMS.exe -ArgumentList --quiet, --wait, --norestart -Wait
```

- `vagrant winrm` gaf een time-out tijdens de installatie (client met 2 GB, lange download), maar de installatie liep in de VM gewoon verder. Gecontroleerd: geen installatieprocessen meer, map van SSMS 22 aanwezig.

- SSMS 22 op de client verbonden met:
  - `server2` en `server3` met Windows-authenticatie (`WS26-JD\j.doe.adm`)
  - `sql-listener` met SQL-authenticatie (`sa`)
  - Telkens *Trust server certificate* aangevinkt (zelfondertekend SQL-certificaat).
- `hogent_db (Synchronized)` zichtbaar op server2 en server3, `ws26-ag (Primary)` op server2.
- Eerste verbinding met server3 gaf een pre-login time-out (host op ±93 % RAM met alle vier de VM's aan). Opgelost met *Connect Timeout* 60 seconden. Voor de demo: verbindingen vooraf openen.

***

### Failovertest 1: server2 uit

- Vooraf gebruiker `voor-failover@ws26-jd.hogent` geregistreerd in de app (server2 primair).
- `vagrant halt server2`: AG automatisch naar server3 (quorum: server3 + witness).
- Gebruiker `na-failover@ws26-jd.hogent` geregistreerd na de failover.
- Inloggen gaf bij beide *Invalid login attempt*. Oorzaak: de Identity-template vereist een bevestigd account (`EmailConfirmed = 0`), los van de failover.
- Via SSMS op `sql-listener` (`sa`): verbonden met `server3`, beide gebruikers aanwezig. De gebruiker die op server2 werd aangemaakt staat dus ook op server3 (synchrone replicatie, geen dataverlies).
- Accounts bevestigd met `UPDATE hogent_db.dbo.AspNetUsers SET EmailConfirmed = 1`. Voor de demo: bevestigen via de link in de app.

***

### Failovertest 2: server3 uit

- `vagrant up server2`: server2 kwam terug als `SECONDARY`, inhalen gelukt, beide replica's `SYNCHRONIZED`/`HEALTHY`. Geen automatische terugschakeling naar server2 (bewust gedrag van een AG).
- `vagrant halt server3`: AG en `Cluster Group` automatisch naar server2 (quorum: server2 + witness).
- App: inloggen met alle gebruikers lukt, nieuwe gebruiker `na-failover2@ws26-jd.hogent` geregistreerd.
- SSMS via `sql-listener` (`sa`): verbonden met `server2`, alle vier de gebruikers aanwezig.
- Vagrant zette server3 nog altijd hard uit ondanks `config.windows.halt_timeout`. Daarom ook `config.vm.graceful_halt_timeout = 300` toegevoegd.
- Status: volledige failover in beide richtingen getest met app en SSMS.

***

## 2026-11-29 — Checklist demo deel 2 overlopen

- Checklist van Orion vergeleken met wat getest is. Enige ontbrekende onderdeel: Failover Cluster Manager op de client.
- `Rsat.FailoverCluster.Management.Tools~~~~0.0.1.0` toegevoegd aan `scripts/client/install-rsat.ps1` en opnieuw uitgevoerd:

```powershell
vagrant provision client --provision-with client-rsat
```

- Duurde ±45 minuten (Features on Demand via Windows Update, client met 2 GB RAM). Voortgang opgevolgd via `Get-WindowsCapability` (`NotPresent` → `Staged` → `Installed`) en `C:\Windows\Logs\CBS\CBS.log`. Geen herstart nodig.
- Gecontroleerd op de client:
  - DNS Manager: `ws26-cluster` → `192.168.26.40`, `sql-listener` → `192.168.26.41` (buiten DHCP-scope `.100–.200`)
  - Certification Authority (server3) → Issued Certificates: request ID 7, template Web Server, geldig tot 27/11/2028 (certificaat van `intranet.WS26-JD.hogent`)

***
