# Draaiboek demo — Deel 2 (IIS met SQL failover)

Eindvideo maximaal **6 minuten** (harde limiet, na montage). Webcam en microfoon verplicht. Wachttijden tijdens `vagrant halt` / `vagrant up` worden bij de montage weggeknipt of versneld.

## Voorbereiding (niet opnemen)

1. Op de host alles sluiten behalve VirtualBox, een terminal en het opnameprogramma.
2. VM's starten en ±5 minuten laten stabiliseren:

```powershell
vagrant up server1
vagrant up server2 server3
vagrant up client
```

3. Beginsituatie controleren: server2 `PRIMARY`, server3 `SECONDARY`, beide `SYNCHRONIZED`. Is server3 primair, eerst terugzetten:

```powershell
vagrant winrm server2 -c 'Get-ClusterGroup | Select-Object Name, OwnerNode, State'
```

4. Op de client (ingelogd als `WS26-JD\j.doe.adm`) openen en laten openstaan:
   - **Failover Cluster Manager** → verbonden met `ws26-cluster` → *Reset Recent Events*
   - **DNS Manager** → `server1` → `WS26-JD.hogent`
   - **Certification Authority** → `server3` → *Issued Certificates* (kolom *Requester Name* breder gezet)
   - **SSMS** met drie verbindingen (Connect Timeout 60, Trust server certificate):
     - `server2` en `server3` — Windows Authentication
     - `sql-listener` — `sa` / `Sql@dmin2026!`
   - In SSMS een querytab op `sql-listener` met:

```sql
SELECT @@SERVERNAME AS ActieveNode;

SELECT ar.replica_server_name AS Replica, ars.role_desc AS Rol,
       drs.synchronization_state_desc AS Sync
FROM sys.availability_replicas ar
JOIN sys.dm_hadr_availability_replica_states ars ON ar.replica_id = ars.replica_id
LEFT JOIN sys.dm_hadr_database_replica_states drs ON ar.replica_id = drs.replica_id;

SELECT Email FROM hogent_db.dbo.AspNetUsers;
```

   - **Edge** op `https://intranet.WS26-JD.hogent`, uitgelogd. Testgebruiker die al bevestigd is (bv. `demo@ws26-jd.hogent`).
5. Terminal op de host in de projectmap, klaar voor `vagrant halt server2`.

## Tijdlijn

| Tijd | Onderdeel | Wat tonen | Wat zeggen (kort) |
|---|---|---|---|
| 0:00–0:40 | **Introductie** | Webcam / Failover Cluster Manager | Gekozen voor een **Always On Availability Group** i.p.v. FCI: geen gedeelde opslag nodig, databank staat op beide nodes, op elke node apart in te loggen. SQL Server 2025 op server2 en server3 geïnstalleerd met `ConfigurationFile.ini` (Mixed Mode, Domain Admins sysadmin, max 768 MB), Always On aangezet, endpoints op 5022, AG en listener aangemaakt met T-SQL. |
| 0:40–1:25 | **Cluster + quorum** | FCM: *Summary* (witness, current host), *Nodes* (beide Up, 1 vote), *Roles* (`ws26-ag` op server2). *Summary* → regel *Witness* en *Cluster Core Resources* → *File Share Witness* Online (quorumwizard niet openen). | Twee nodes = bij uitval van één geen meerderheid. **File share witness** op server1 als derde stem: 2 van 3 blijft over. |
| 1:25–1:45 | **DNS** | DNS Manager: `ws26-cluster` → `.40`, `sql-listener` → `.41` | Vaste IP's buiten de DHCP-scope `.100–.200`. |
| 1:45–2:35 | **SQL Server** | SSMS: `hogent_db (Synchronized)` onder server2 en server3, `ws26-ag (Primary)`. Op beide nodes *Security → Logins*: `WS26-JD\SERVER1$`. Verbinding `sql-listener` als `sa`. | Domeingebruiker op beide nodes, `sa` via de listener. Logins worden niet gerepliceerd, dus `SERVER1$` (app pool van IIS) op beide nodes aangemaakt. Bij een AG is de listener de "clusternaam" voor SQL. |
| 2:35–3:15 | **IIS + certificaat** | Edge: site + slotje → certificaat (`intranet.WS26-JD.hogent`, uitgegeven door `WS26-JD-Root-CA`). CA-console: *Issued Certificates* ID 7, requester `SERVER1$`. | Certificaat van de eigen CA, vertrouwd via de GPO uit deel 1. App verbindt met `sql-listener`, niet met een node. |
| 3:15–4:20 | **Failover 1** | SSMS query: actieve node = server2. Terminal: `vagrant halt server2` → **wachttijd knippen**. FCM *Refresh*: server2 Down, `ws26-ag` op server3. SSMS: rechtstreeks op **server3** (Windows-auth) → `hogent_db (Synchronized)`, `ws26-ag (Primary)`. SSMS query op listener: `server3`, gebruikers intact. Edge: inloggen. | Server2 valt uit → cluster schakelt automatisch naar server3. Inloggen op de andere node lukt, databank zichtbaar. Via de listener blijft alles werken, geen data verloren. |
| 4:20–5:20 | **Failover 2** | `vagrant up server2` → **wachttijd knippen** tot SYNCHRONIZED. FCM: beide Up, actieve node = server3. `vagrant halt server3` → **wachttijd knippen**. FCM: `ws26-ag` terug op server2. SSMS: rechtstreeks op **server2** (Windows-auth) → `hogent_db (Synchronized)`, `ws26-ag (Primary)`. SSMS query op listener + Edge inloggen. | Server2 komt terug als secundair (geen automatische terugschakeling). Pas na SYNCHRONIZED server3 uitzetten. |
| 5:20–5:55 | **Problemen & oplossing** | Webcam of logboek | 1) Firewallscript schakelde de ingebouwde clusterregels uit; intern verkeer loopt via de virtuele adapter (169.254.x.x) → regels `FailoverClust*` behouden. 2) `Enable-SqlAlwaysOn` faalde omdat server2 toen niet in het cluster zat → registerschade, SQL herinstalleerd. 3) SQL mocht het cluster niet beheren → groep `SQLServerHADRUser$MSSQLSERVER` via Disable/Enable. |

## Aandachtspunten

- Na `vagrant up` minstens 3 minuten wachten (SQL start ±2 minuten na de VM).
- Server3 pas uitzetten als server2 `SYNCHRONIZED` is, anders gaat de databank offline.
- Eerste refresh in SSMS/Edge na een failover kan een fout geven: één keer opnieuw proberen.

## Na de opname

1. Video monteren: wachttijden wegknippen of versnellen, eindduur < 6:00.
2. Video terugkijken: geluid en webcam ok.
3. Uploaden naar Panopto en delen met `jeroen.courtens@hogent.be` en `pieterjan.maenhaut@hogent.be`.
4. Panopto-link indienen via de **opdrachten-module op Orion**.
5. Deadline: **zondag 13/12/2026, 15:00**.
