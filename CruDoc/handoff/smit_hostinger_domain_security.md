# For Smit: lock down svayatta.in at Hostinger

**Why:** the Super Admin console (superadmin.svayatta.in) now controls every vendor API key through the new API gateway. If someone took over the svayatta.in domain, they could point superadmin.svayatta.in or api.svayatta.in at their own server, or receive our sign-in emails. These steps stop the domain from being moved or its DNS from being forged. You have the Hostinger login, so this one is yours. About 15 minutes.

svayatta.in is registered at Hostinger and uses Hostinger's nameservers (`atlas.dns-parking.com`, `hyperion.dns-parking.com`).

## 1. Turn on the domain lock (transfer lock)

1. Sign in at https://hpanel.hostinger.com.
2. Left menu: **Domains** → click **svayatta.in**.
3. Find **Domain lock** (also called "Transfer lock"; it may be under **Overview** or **Domain settings**) and switch it **ON**.
4. While you're there, check that **Privacy protection** is ON and that the registrant email is a company mailbox (info@svayatta.in), not a personal one.

Check: the page shows the domain lock as enabled. A WHOIS lookup (https://lookup.icann.org/en/lookup → svayatta.in) should show `clientTransferProhibited` under status. It can take a few hours to appear.

## 2. Turn on DNSSEC

1. Same domain page → **DNS / Nameservers** (or **DNS Zone**).
2. Find **DNSSEC** and switch it **ON**. Because we use Hostinger's own nameservers, Hostinger signs the zone and adds the DS record for us.
3. If there is no DNSSEC switch, open Hostinger live chat and ask: "Please enable DNSSEC for svayatta.in on your nameservers." They do it in a few minutes.

Check after about an hour: https://dnssec-analyzer.verisignlabs.com/svayatta.in should be all green.

## 3. Hostinger account itself

1. **Account → Security**: turn on **two-factor authentication** (authenticator app, not SMS) for the Hostinger account.
2. Make sure the account email is one only you and Soham control, and that mailbox also has 2FA.
3. Remove any old team members or API tokens in hPanel you don't recognise.

## 4. Optional, do it with Soham: CAA records

A CAA record says which certificate companies may issue HTTPS certificates for svayatta.in. It blocks an attacker from getting a fake certificate elsewhere. **Careful:** a wrong CAA record breaks certificate renewal for our sites, so first check which certificate company each live site uses (click the padlock in the browser → certificate → "Issued by"):
- superadmin.svayatta.in (Vercel)
- svayatta.in and www (Hostinger)
- api.svayatta.in (Google Cloud Run, once it's live)

Usually that's Let's Encrypt and Google Trust Services. Then add in **DNS Zone**, one record per company:

| Type | Name | Flag | Tag | Value |
|---|---|---|---|---|
| CAA | @ | 0 | issue | letsencrypt.org |
| CAA | @ | 0 | issue | pki.goog |
| CAA | @ | 0 | iodef | mailto:info@svayatta.in |

Add a line for any other issuer you saw, such as `sectigo.com`.

## Done means

- [ ] Domain lock ON (WHOIS shows clientTransferProhibited)
- [ ] DNSSEC ON (Verisign analyzer green)
- [ ] Hostinger account 2FA ON, no unknown users or tokens
- [ ] (optional) CAA records added after checking current issuers

Tell Soham when it's done.
