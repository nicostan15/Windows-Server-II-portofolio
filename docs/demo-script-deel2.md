# Demo-script — Deel 2 (IIS met SQL failover)

Per blok: **TOON** = wat je op het scherm doet, **ZEG** = wat je vertelt.
Eindvideo max. 6 minuten (na montage). ✂ = wachttijd die je bij de montage wegknipt of versnelt.
Voorbereiding: zie `draaiboek-demo-deel2.md`.

---

## 1. Introductie (0:00 – 0:40)

**TOON:** webcam, daarna Failover Cluster Manager (Summary van `ws26-cluster`).

**ZEG:**
> Hallo, ik ben Nicholas Stanescu en dit is mijn demo van deel 2 van Windows Server II.
> Ik heb gekozen voor een Always On Availability Group en niet voor een Failover Cluster Instance. Bij een AG heb je geen gedeelde opslag nodig, wat op VirtualBox veel eenvoudiger is. Elke node heeft een eigen kopie van de databank, dus je kan op beide nodes inloggen en de databank staat op beide.
> SQL Server 2025 heb ik op server2 en server3 geïnstalleerd met een configuratiebestand: Mixed Mode voor het sa-account, Domain Admins als sysadmin en een geheugenlimiet. Daarna heb ik Always On aangezet, endpoints op poort 5022 gemaakt en de AG en de listener aangemaakt met T-SQL.

---

## 2. Cluster en quorum (0:40 – 1:25)

**TOON:** Summary → wijs naar *Witness* en *Current Host Server*.

**ZEG:**
> Dit is mijn Windows-cluster ws26-cluster met server2 en server3 als nodes.

**TOON:** klik **Nodes**.

**ZEG:**
> Beide nodes staan op Up en hebben elk één stem.

**TOON:** klik **Roles**.

**ZEG:**
> De availability group ws26-ag draait als clusterrol. De actieve node is nu server2.

**TOON:** klik links op `ws26-cluster` → in de *Summary* de regel **Witness: File Share Witness (\\server1\ClusterWitness)** → naar beneden scrollen naar **Cluster Core Resources** → *File Share Witness* staat *Online*. (Niet de quorumwizard openen.)

**ZEG:**
> Met twee nodes heb je een probleem: valt er één uit, dan heb je maar de helft van de stemmen en geen meerderheid. Daarom heb ik een file share witness op server1 als derde stem. Valt een node uit, dan blijven er twee van de drie stemmen over en blijft het cluster draaien.

---

## 3. DNS (1:25 – 1:45)

**TOON:** DNS Manager → `ws26-cluster` en `sql-listener` (Properties openen).

**ZEG:**
> In DNS staat de clusternaam op 192.168.26.40 en de listener op .41. Dat zijn vaste adressen buiten mijn DHCP-scope, die van .100 tot .200 loopt.

---

## 4. SQL Server (1:45 – 2:35)

**TOON:** SSMS → onder server2 en server3 *Databases* open: `hogent_db (Synchronized)`.

**ZEG:**
> In SSMS op de client ben ik met mijn domeingebruiker j.doe.adm verbonden met server2 en server3. De databank van de webapp, hogent_db, staat op beide nodes en is gesynchroniseerd.

**TOON:** onder server2 *Always On High Availability* → `ws26-ag (Primary)`.

**ZEG:**
> Hier zie je dat server2 de primaire replica is.

**TOON:** op server2 en server3 *Security → Logins* → `WS26-JD\SERVER1$`.

**ZEG:**
> De webapp draait in IIS op server1 en logt in als het computeraccount SERVER1$. Logins worden niet gerepliceerd door een AG, dus ik heb die login op beide nodes aangemaakt. De gebruiker in de databank wordt wel mee gerepliceerd.

**TOON:** verbinding `sql-listener (sa)` → query `SELECT @@SERVERNAME` uitvoeren.

**ZEG:**
> Via de listener ben ik ingelogd met het sa-account. De listener is bij een AG de naam waarmee je met het cluster verbindt. Hij wijst altijd naar de primaire node, nu server2.

---

## 5. IIS en certificaat (2:35 – 3:15)

**TOON:** Edge → `https://intranet.WS26-JD.hogent` → slotje → certificaat.

**ZEG:**
> De webapp is bereikbaar via https://intranet.WS26-JD.hogent, zonder certificaatwaarschuwing. Het certificaat is uitgegeven aan intranet.WS26-JD.hogent door mijn eigen CA, WS26-JD-Root-CA. De client vertrouwt die CA via de GPO uit deel 1.

**TOON:** CA-console → *Issued Certificates* → ID 7 (requester `SERVER1$`, template Web Server).

**ZEG:**
> Op de CA zie je het certificaat bij de uitgegeven certificaten, aangevraagd door server1 met het Web Server-template.
> De connection string van de app wijst naar de listener en niet naar een vaste node. Zo blijft de app werken na een failover.

---

## 6. Failover 1 — server2 uit (3:15 – 4:20)

**TOON:** SSMS → query uitvoeren (ActieveNode = server2, rollen, gebruikers).

**ZEG:**
> Beginsituatie: server2 is de actieve node en beide replica's zijn gesynchroniseerd. Nu zet ik server2 uit.

**TOON:** terminal → `vagrant halt server2` ✂

**TOON:** FCM → *Nodes* refresh (server2 Down) → *Roles* (`ws26-ag` op server3).

**ZEG:**
> Server2 staat uit. Het cluster heeft de availability group automatisch naar server3 verplaatst. Dankzij de witness is er nog een meerderheid.

**TOON:** SSMS → verbinding `server3` (Windows Authentication) → *Databases* refresh → `hogent_db (Synchronized)` → *Always On High Availability* → `ws26-ag (Primary)`.

**ZEG:**
> Ik log rechtstreeks in op de andere node, server3, met mijn domeingebruiker. De databank van de webapp is daar zichtbaar en server3 is nu de primaire replica.

**TOON:** SSMS → `sql-listener` opnieuw verbinden indien nodig → query uitvoeren.

**ZEG:**
> Via dezelfde listener kom ik nu op server3 uit. Alle gebruikers zijn er nog, de databank is intact.

**TOON:** Edge → refresh → inloggen met de testgebruiker.

**ZEG:**
> En de webapp werkt nog, ik kan gewoon inloggen.

---

## 7. Failover 2 — server3 uit (4:20 – 5:20)

**TOON:** terminal → `vagrant up server2` ✂ (wachten tot SYNCHRONIZED)

**TOON:** FCM *Nodes* (beide Up) en *Roles* (`ws26-ag` op server3) + SSMS query (server3 primair, beide SYNCHRONIZED).

**ZEG:**
> Server2 is terug en beide nodes staan weer op Up. Server2 is nu secundair. Een AG schakelt niet automatisch terug, de actieve node blijft server3. Server2 heeft de wijzigingen ingehaald en is weer gesynchroniseerd. Nu zet ik server3 uit.

**TOON:** terminal → `vagrant halt server3` ✂

**TOON:** FCM *Roles* (`ws26-ag` op server2).

**ZEG:**
> De availability group staat weer op server2, de node die eerst actief was.

**TOON:** SSMS → verbinding `server2` (Windows Authentication) → *Databases* refresh → `hogent_db (Synchronized)` → `ws26-ag (Primary)`.

**ZEG:**
> Ook nu log ik rechtstreeks in op de overgebleven node, server2. De databank is er en server2 is weer primair.

**TOON:** SSMS → `sql-listener` query → Edge inloggen.

**ZEG:**
> Via de listener kom ik op server2 uit, de gebruikers zijn er nog en de webapp werkt nog.

---

## 8. Problemen en oplossingen (5:20 – 5:55)

**TOON:** webcam of logboek `status-log-deel2.md`.

**ZEG:**
> Ik ben drie grote problemen tegengekomen.
> Ten eerste schakelde mijn firewallscript uit deel 1 bij elke herstart de ingebouwde clusterregels uit. Intern clusterverkeer loopt via een virtuele adapter met een 169.254-adres, waardoor server2 niet meer in het cluster kon. Ik heb die regels in mijn script laten behouden.
> Ten tweede liep Enable-SqlAlwaysOn op server2 mis omdat server2 op dat moment niet in het cluster zat. Dat liet registerschade achter, dus heb ik SQL op server2 opnieuw geïnstalleerd.
> Ten derde had SQL daarna geen rechten op het cluster. Door Always On uit en weer aan te zetten kreeg SQL die rechten via de groep SQLServerHADRUser.
> Dat was mijn demo, bedankt om te kijken.

---

## Na de opname

- Server3 terug aanzetten: `vagrant up server3`.
- Video monteren: wachttijden (✂) wegknippen of versnellen, eindduur onder 6:00.
- Video terugkijken: geluid en webcam ok.
- Uploaden naar Panopto en delen met `jeroen.courtens@hogent.be` en `pieterjan.maenhaut@hogent.be`.
- Panopto-link indienen via de **opdrachten-module op Orion**, vóór **zondag 13/12/2026, 15:00**.
