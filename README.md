# PocketDesk

Un „mini Mac” pe iPhone, în stilul Samsung DeX. Conectezi iPhone-ul la un monitor, iar pe monitor apare un desktop cu bară de meniu, Dock și ferestre care se pot muta și redimensiona. Telefonul devine trackpad și tastatură.

## Cum funcționează

- **Monitorul** primește o scenă separată (`windowExternalDisplayNonInteractive`), în care aplicația își desenează singură desktopul. Pe iOS 27+ scena e cerută prin `registerSceneAccessory` (`Sources/App/Scenes.swift`).
- **Ferestrele** sunt `WKWebView`-uri în mod desktop (Outlook, Teams, Lightroom, Xbox Cloud etc., lista e în `Sources/Desktop/Catalog.swift`), plus aplicații native: Poze, Notițe, Ajutor.
- **Aplicațiile de sistem** (Setări, Fișiere, Calculator, Widget-uri, Activitate, Adaugă aplicații) sunt desenate din `Sources/System/system.html` și vorbesc cu aplicația prin `SystemBridge.swift`.
- **Ferestrele** se lipesc de margini, au ecran complet și meniu de click dreapta (două degete pe trackpad). Scurtăturile sunt în Setări → Scurtături.
- **Aplicațiile din App Store** sunt scurtături: iOS nu permite aplicații străine în ferestre.
- **Ecranul principal** e în stil iPadOS, cu widget-uri. Biblioteca de aplicații e ultima pictogramă din Dock.
- **Fundalul** se schimbă din aplicația Fundal sau din vizualizatorul de poze (`Sources/Desktop/Wallpaper.swift`).
- **Iconițele** oficiale se descarcă la rulare din App Store sau de pe site (`Sources/Desktop/IconStore.swift`); nu sunt incluse în repo. Butonul cu pioneză de pe telefon adaugă sau scoate pagina curentă.
- **Premiere Pro și jocurile de PC** nu rulează pe iPhone. Se transmit de pe PC cu Sunshine + Moonlight.
- **Întrebările paginilor** (cameră, microfon, încărcare de fișiere, liste) apar pe telefon.
- **Controllerul de joc** e citit cu GameController și trimis paginii active prin `navigator.getGamepads()`.
- **Monitorul nu primește atingeri**, așa că aplicația desenează propriul cursor. Click-urile, scroll-ul și textul ajung în pagini prin JavaScript, la coordonatele cursorului (`Sources/Desktop/WebSupport.swift`).
- **Telefonul** are bara de adrese, butoanele Înapoi, Reîncarcă, Fereastră nouă și Tastatură, trackpad-ul și un slider pentru viteza cursorului.

## Gesturi pe trackpad

| Gest | Acțiune |
|---|---|
| Un deget | Mișcă cursorul (cu accelerație) |
| Atingere | Click |
| Două degete | Scroll |
| Ține apăsat ~0,35 s, apoi trage | Mută fereastra (din bara de titlu) sau o redimensionează (din colțul dreapta-jos) |
| Butoanele roșu, galben și verde | Închide, minimizează, maximizează |

## Cu un Mac și Xcode 27

În Xcode: **Integrate → Clone…**, lipește `https://github.com/eliseidura11/pocketdesk`, alege-ți contul la **Signing & Capabilities → Team**, selectează iPhone-ul și apasă **Run**. Pentru o versiune nouă: **Integrate → Pull…**, apoi **Run**.

## Compilare fără Mac (GitHub Actions)

1. Creează un repo nou pe GitHub și urcă în el conținutul acestui folder.
2. La fiecare push pe `main`, workflow-ul `.github/workflows/build.yml` rulează pe un Mac cu Xcode 27 găzduit de GitHub. Compilează proiectul și produce `PocketDesk-unsigned.ipa`.
3. Deschide **Actions → Build IPA → ultimul run → Artifacts** și descarcă `PocketDesk-unsigned-ipa`.

Într-un repo **public**, minutele de macOS sunt gratuite. Într-un repo privat se consumă din cota lunară, iar un minut de macOS contează de 10 ori mai mult decât unul de Linux.

## Instalare pe iPhone

IPA-ul nu e semnat. Îl semnezi la instalare cu Apple ID-ul tău, folosind un tool de sideload (de exemplu Sideloadly pe Windows, sau AltStore):

1. Pe iPhone: **Setări → Confidențialitate și securitate → Mod dezvoltator → Activat**, apoi repornește telefonul.
2. Instalează IPA-ul cu tool-ul ales și Apple ID-ul tău.
3. Pe iPhone: **Setări → General → VPN și gestionare dispozitive** și marchează profilul de developer ca de încredere.

Cu un Apple ID gratuit, aplicația expiră după 7 zile și trebuie reinstalată. Cu un cont Apple Developer plătit, ține un an.

## Cerințe hardware

- Un iPhone cu USB-C (15 sau mai nou) și un cablu sau adaptor USB-C către HDMI/DisplayPort. Merge și prin AirPlay (Oglindire ecran).
- O tastatură Bluetooth e opțională. Activează butonul de tastatură din aplicație ca să trimită textul spre fereastra activă.

## Limitări cunoscute

- Nu poți deschide în ferestre alte aplicații instalate pe iPhone. iOS nu permite asta, așa că în ferestre rulează doar web app-uri.
- Google poate bloca autentificarea în browsere integrate („acest browser poate să nu fie sigur”). Pentru Gmail s-ar putea să fie nevoie de o altă metodă de autentificare.
- Click-urile sunt evenimente sintetice. Majoritatea site-urilor le acceptă, dar conținutul din `iframe`-uri, canvas-urile (de exemplu editorul Figma) și editoarele complexe (Google Docs) pot să nu răspundă la click sau la tastare.
- **VS Code** rulează ca vscode.dev. Pentru terminal, conectează-l la PC cu Remote Tunnels.
- Selecția de text, și dublu-click-ul nu sunt încă implementate.
- API-ul `UISceneAccessory` e nou în iOS 27. Dacă build-ul dă eroare exact la `registerExternalDisplay()`, numele din SDK-ul final s-a schimbat și trebuie ajustat acolo.

## Structură

```
PocketDesk.xcodeproj          # proiectul, gata de deschis în Xcode
project.yml                  # sursa proiectului (XcodeGen), doar pentru schimbări de setări
Config/                      # versiunea și Info.plist
Sources/App/                 # AppDelegate, scenele telefon + monitor
Sources/Desktop/             # modelul, starea, desktopul desenat, suportul web
Sources/System/              # setări, fișiere, informații despre telefon, mouse
Sources/Apps/                # galeria, PC la distanță
Sources/Phone/               # UI-ul de pe telefon, trackpad, captura tastaturii
.github/workflows/build.yml  # build IPA în cloud
```
