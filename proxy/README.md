# Elsewhere personal proxy

A small server that:

- **locks everything behind your password.** The password is checked on the server, and only a scrambled (hashed) copy is stored.
- **shows your Elsewhere start page** with a **Private mode** switch.
- **opens websites through the proxy** in a mini browser with back, forward, reload and an address bar.

The proxy engine is [Ultraviolet](https://github.com/titaniumnetwork-dev/Ultraviolet), and traffic travels through an encrypted tunnel called [Wisp](https://github.com/MercuryWorkshop/wisp-js).

---

## Option VPS (recommended): your own server, set up from your phone

1. On DigitalOcean: **Create → Droplets**. Pick **Ubuntu 24.04**, the cheapest **Basic** plan, and set a **root password**.
2. Open **Advanced options → Add Initialization scripts (free)** and paste:

   ```bash
   #!/bin/bash
   PASSWORD='put-your-password-here'
   curl -fsSL https://raw.githubusercontent.com/dtg82whgps-bot/elsewhere/claude/quirky-volta-mcdhz7/proxy/vps-setup.sh | PASSWORD="$PASSWORD" bash
   ```

3. Create the Droplet. After about 5 minutes, open `https://YOUR-IP-WITH-DASHES.sslip.io`. For example, IP `164.90.12.34` becomes `https://164-90-12-34.sslip.io`.

To run these commands, use the Droplet's **Console** button:
- `elsewhere-password` changes the password.
- `elsewhere-update` gets the newest version.
- `cat /var/log/elsewhere-setup.log` shows the setup log if something went wrong.

## Option A: put it online (use it from any device)

This uses [Render](https://render.com). It has a free plan, and you don't need to install anything.

1. Make a Render account and click **New → Web Service**.
2. Connect your GitHub and pick the **elsewhere** repository.
3. Fill in these settings:
   - **Root Directory:** `proxy`
   - **Build Command:** `npm install`
   - **Start Command:** `npm start`
   - **Instance type:** Free
4. Under **Environment Variables**, add:
   - **Key:** `PASSWORD`
   - **Value:** the password you want
5. Click **Create Web Service**. After a couple of minutes, Render gives you an address like `https://elsewhere-xxxx.onrender.com`. Open it, type your password, and you're in.

Good to know about the free plan:

- It goes to sleep after about 15 minutes of not being used. The first visit after that takes about a minute to load.
- Whenever it restarts, you'll need to log in again.

Your repository is public, so anyone can read this code, but your password is only stored in Render's settings, never in the code. Read your host's rules before using it: this proxy is locked to just you, but some hosts don't allow proxies at all.

## Option B: run it on your own computer

This doesn't change your IP address, because the traffic still leaves from your own computer. It's mainly useful for trying it out.

1. Install **Node.js** (the "LTS" version) from https://nodejs.org.
2. Download this repository (on GitHub: **Code → Download ZIP**) and unzip it.
3. Open a terminal in the `proxy` folder and run:

   ```
   npm install
   npm run set-password
   npm start
   ```

4. Open http://localhost:8080 and log in.

---

## Using it

- **Private mode** is the switch under the search bar on the start page. When it's on, the sites you open, your searches and your shortcuts all go through the proxy. Turn it off to open sites normally.
- The **lock button** (top right) logs you out.
- After **5 wrong passwords** you have to wait, and the wait doubles each time.
- To **change the password**, change `PASSWORD` in Render's settings, or run `npm run set-password` again on your computer.

## Limits (be aware)

- **Some big sites fight proxies.** Google, YouTube, Instagram and banking sites may show "are you a robot?" checks or not work fully. Logging into accounts through any proxy is risky. Do your important logins normally.
- **It doesn't hide you from the proxy host.** Whoever runs the server can see what goes through it. For privacy from your Wi-Fi or internet provider, a reputable VPN is still the better tool.
- **Some things on the start page load directly, not through the proxy:** search suggestions and quick results (from Wikipedia) and shortcut icons (from DuckDuckGo).
