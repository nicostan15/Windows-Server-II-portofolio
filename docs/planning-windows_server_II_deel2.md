# Planning Windows Server II — Deel 2 (IIS met SQL failover)

**Start:** 26/11/2026 · **Deadline indienen:** zondag 13/12/2026, 15:00
**Oplevering:** demo-video (max. 6 min, webcam + micro verplicht), delen via Panopto met beide lectoren.

Details, problemen en oplossingen per dag staan in [status-log-deel2.md](status-log-deel2.md).

---

## Aanpak

- Gekozen voor een **Always On Availability Group (AG)** i.p.v. een Failover Cluster Instance (FCI):
  - Geen gedeelde opslag nodig (geen iSCSI op VirtualBox).
  - Databank staat op beide nodes en je kan op elke node apart inloggen, zoals de demo-checklist vraagt.
- Clusternodes: server2 en server3. Quorum via file share witness op server1.
- Adresplan (buiten DHCP-scope `.100–.200`):

| Naam | IP | Doel |
|---|---|---|
| `ws26-cluster` | 192.168.26.40 | WSFC-beheernaam (CNO) |
| `sql-listener` | 192.168.26.41 | AG-listener, hiermee verbinden de app en SSMS |

---

## Fase 1 — 26/11: Voorbereiding

- [x] Snapshot `deel1-af` van de werkende omgeving uit deel 1
- [x] Firewallregels voor deel 2 in `configure-firewall.ps1` (443 op server1; 1433, 5022, 3343, 445, 135 + RPC op server2/server3)
- [x] RAM afgestemd op een host met 16 GB: server1 1536 MB, server2/server3/client 2048 MB, SQL max memory 768 MB
- [x] SQL Server 2025 ISO in `iso/` (`*.iso` staat in `.gitignore`)
- [x] Serviceaccount `svc-sql` in `OU=Beheer`

## Fase 2 — 27/11: Windows Server Failover Cluster

- [x] Failover Clustering op server2 en server3, geautomatiseerd via `scripts/install-failover-clustering.ps1`
- [x] `Test-Cluster` uitgevoerd (`ClusterConditionallyApproved`, verwachte waarschuwingen door NAT)
- [x] Cluster `ws26-cluster` aangemaakt op 192.168.26.40, NAT-netwerk uit het cluster gehaald (rol `None`)
- [x] File share witness `\\server1\ClusterWitness`
- [x] Snapshot `fase2-cluster`

## Fase 3 — 27/11 t/m 28/11: SQL Server 2025

- [x] Installatie op server2 en server3 via `scripts/sql/ConfigurationFile.ini` (default instance, Mixed Mode, Domain Admins sysadmin, TCP aan)
- [x] Always On aangezet op beide nodes (`Enable-SqlAlwaysOn`, lokaal uitgevoerd)
- [x] Ingebouwde firewallregels `FailoverClust*` behouden in het firewallscript
- [x] Snapshot `fase3-sql`

## Fase 4 — 28/11: Availability Group en listener

- [x] `hogent_db` aangemaakt (recovery model FULL + full backup)
- [x] Endpoint `Hadr_endpoint` op TCP 5022 op beide nodes
- [x] AG `ws26-ag`: synchronous commit, automatic failover, automatic seeding
- [x] CNO `ws26-cluster$` rechten op `OU=Servers`, listener `sql-listener` op 192.168.26.41:1433
- [x] Manuele failover in beide richtingen getest
- [x] Snapshot `fase4-ag`

## Fase 5 — 28/11: Blazor-app via HTTPS op server1

- [x] ASP.NET Core 6.0.36 Hosting Bundle op server1
- [x] Certificaat `intranet.WS26-JD.hogent` van `WS26-JD-Root-CA` (template `WebServer`)
- [x] IIS-site `hogent-app` op 443 (SNI), app pool No Managed Code
- [x] Connection string naar `sql-listener` met `MultiSubnetFailover=True`
- [x] Login `WS26-JD\SERVER1$` op beide nodes, na eerste start teruggezet naar `db_datareader` + `db_datawriter`
- [x] `halt_timeout` en `graceful_halt_timeout` op 300 s in de Vagrantfile

## Fase 6 — 28/11 t/m 29/11: Testen vanaf de client

- [x] Edge: `https://intranet.WS26-JD.hogent` zonder certificaatwaarschuwing
- [x] SSMS 22 op de client: server2 en server3 (Windows-auth), `sql-listener` (`sa`)
- [x] Failovertest 1: server2 uit → AG naar server3, app en data intact
- [x] Failovertest 2: server3 uit → AG naar server2, app en data intact
- [x] Failover Cluster Manager toegevoegd aan `scripts/client/install-rsat.ps1`
- [x] Demo-checklist van Orion overlopen

## Fase 7 — 30/11 t/m 13/12: Video & indienen

- [x] Draaiboek ([draaiboek-demo-deel2.md](draaiboek-demo-deel2.md)) en demo-script ([demo-script-deel2.md](demo-script-deel2.md))
- [x] Keuze AG i.p.v. FCI bevestigd door de lector
- [x] Volledige test van de omgeving vóór de opname (03/12: cluster, AG, listener, app, client, beide failovers)
- [x] Video opnemen (09/12, webcam + micro)
- [x] Video monteren in DaVinci Resolve: wachttijden geknipt, webcam als overlay, eindduur 5:21
- [x] Export: MP4, H.264, 1920×1080 (11/12)
- [x] Video terugkijken: geluid en beeld ok
- [x] Uploaden naar Panopto in de map `091126_WindowsServerII_StanescuNicholas`; beide lectoren hebben via de map toegang (Maker)
- [x] Panopto-link ingediend via de opdrachten-module op Orion (indiening 65328, 11/12/2026 22:44)
- [x] **Ingediend vóór zondag 13/12/2026, 15:00**

Opmerking: de opdracht op Orion heet "Deel 2 - SharePoint + OneDrive"; dat is de enige opdracht voor deel 2 in de cursus.

---

## Checklist vereisten (voor eigen controle)

| Onderdeel | Vereiste | Status |
|---|---|---|
| Cluster | WSFC met server2 en server3, quorum werkend bij uitval van één node | ✅ |
| SQL Server | Op beide nodes, inloggen met domeingebruiker én `sa` | ✅ |
| Databank | `hogent_db` zichtbaar op beide nodes | ✅ |
| Webapp | Blazor-app via HTTPS op server1, certificaat van eigen CA | ✅ |
| Failover | Eén node uit → app en SSMS blijven werken, in beide richtingen | ✅ |
| Client | SSMS, Failover Cluster Manager, DNS Manager, CA-console | ✅ |
| Video | Max. 6 min, webcam + micro, gedeeld via Panopto | ✅ |
| Indiening | Panopto-link via Orion vóór 13/12/2026 15:00 | ✅ |
