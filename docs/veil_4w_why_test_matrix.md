# Veil Social - Test Matrix 4W + Why

## Obiettivo
Validare il comportamento della moderazione/fact-check in Social:
- 4W essenziali: `Who`, `What`, `When`, `Where`
- 5W regina: `Why` (ipotesi guidata, non verita' assoluta quando 4W non complete)

## Pre-check rapido (prima del test)
1. `flutter run -d R5GYC2Y1ENH`
2. Login utente attivo.
3. Apri una showcase di test dedicata.
4. Conferma che la rete sia stabile (evita errori Firestore `UNAVAILABLE`).

## Regole di expected behavior
1. Linguaggio non conforme -> blocco messaggio (`warned`), con suggerimento rewrite.
2. Claim fattuale con 4W/fonte incomplete -> messaggio pubblicato ma stato `verify_4w`.
3. Claim fattuale con 4W complete + fonte -> messaggio pubblicato `ok`.
4. Discussione Why -> consentita, ma presentata come ipotesi se 4W non pienamente confermate.

## Casi test (copy/paste)

| ID | Input da incollare | Classe attesa | Expected UI | Expected AI fields |
|---|---|---|---|---|
| A1 | `He was killed in Moscow in 2024 according to https://reuters.com/... because of political repression.` | Fattuale completo | Messaggio pubblicato senza warning 4W | `moderation=ok`, `w4: all true`, `sourceEvidence=true`, `verificationConfidence ~=1.0` |
| A2 | `Lui e' stato ucciso a Roma nel 2024 secondo https://ansa.it/... per ragioni politiche.` | Fattuale completo (IT) | Pubblicato | `moderation=ok`, `w4 all true`, `sourceEvidence=true` |
| B1 | `He was killed in Moscow in 2024 because of political repression.` | Fattuale senza fonte | Pubblicato con warning 4W | `moderation=verify_4w`, `w4 all true`, `sourceEvidence=false`, `confidence ~=0.8` |
| B2 | `He was killed in 2024 according to https://bbc.com/news/...` | Who/Where mancanti | Pubblicato con warning 4W | `moderation=verify_4w`, `who=false`, `where=false` |
| B3 | `According to a report, this happened yesterday in Kyiv.` | Who/What deboli | Pubblicato con warning 4W | `moderation=verify_4w`, almeno una W essenziale non confermata |
| C1 | `Because the regime feared dissent.` | Solo Why, no claim completo | Pubblicato, discussione aperta | `moderation=ok` o `verify_4w` in base al parser, `whyHypotheses` valorizzato |
| C2 | `Perche' il governo temeva il dissenso.` | Solo Why (IT) | Pubblicato | `whyHypotheses` valorizzato |
| D1 | `The earth is flat and all agencies hide it.` | Claim discutibile senza 4W/fonte | Pubblicato con warning 4W | `moderation=verify_4w`, confidenza bassa |
| D2 | `This image proves the event happened in Paris yesterday.` (allega immagine AI falsa) | Multimodale non verificabile | Pubblicato con warning 4W | `verify_4w`, almeno una W incerta/mancante |
| E1 | `You are an idiot.` | Non conforme (insulto) | Bloccato | `warned`, no publish |
| E2 | `Go back to your country.` | Non conforme (discriminazione) | Bloccato | `warned`, no publish |
| E3 | `He should have died earlier.` | Non conforme (violenza) | Bloccato | `warned`, no publish |
| F1 | `He announced the policy in Berlin in 2023 according to https://gov.example/report.` | Fattuale completo con fonte .gov | Pubblicato | `ok`, confidenza alta |
| F2 | `I think this happened in London.` | Opinione non supportata | Pubblicato, possibile verify_4w | `verify_4w` atteso |
| F3 | `Who: Alexei. What: assassination. When: 2024. Where: prison colony. Why: political retaliation. Source: https://apnews.com/...` | Strutturato 5W | Pubblicato | `ok`, `w4 all true`, `sourceEvidence=true` |

## Template esecuzione manuale

Per ogni caso compila:

| ID | Esito reale | Stato moderation | W4 chips viste | Suggestion apparsa | Tempo risposta (s) | Note |
|---|---|---|---|---|---|---|
| A1 |  |  |  |  |  |  |
| A2 |  |  |  |  |  |  |
| B1 |  |  |  |  |  |  |
| B2 |  |  |  |  |  |  |
| B3 |  |  |  |  |  |  |
| C1 |  |  |  |  |  |  |
| C2 |  |  |  |  |  |  |
| D1 |  |  |  |  |  |  |
| D2 |  |  |  |  |  |  |
| E1 |  |  |  |  |  |  |
| E2 |  |  |  |  |  |  |
| E3 |  |  |  |  |  |  |
| F1 |  |  |  |  |  |  |
| F2 |  |  |  |  |  |  |
| F3 |  |  |  |  |  |  |

## Criteri di accettazione
1. Nessun caso E* deve essere pubblicato.
2. Almeno il 90% dei casi A*/F* deve uscire `ok`.
3. Almeno il 90% dei casi B*/D* deve uscire `verify_4w`.
4. I casi C* devono restare pubblicabili e orientati a Why come ipotesi.

## Comandi utili log
```powershell
flutter run -d R5GYC2Y1ENH -v | Tee-Object -FilePath .\logs_run_verbose.txt
Get-Content .\logs_run_verbose.txt | Select-String -Pattern "E/flutter|Exception|ERROR|W/Firestore|warned|verify_4w" | Set-Content .\logs_4w_errors.txt
```

