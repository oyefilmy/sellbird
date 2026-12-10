# Run Sellbird for Oyefilmy on a server

This keeps Sellbird finding leads and sending email around the clock, even with your laptop off.

1. Rent a small Ubuntu 24.04 server (1 GB RAM or more), for example DigitalOcean (Bangalore) or AWS Lightsail (Mumbai).
2. Sign in to it as root and run:

   ```bash
   curl -fsSL https://raw.githubusercontent.com/oyefilmy/sellbird/main/deploy/setup-server.sh -o setup.sh && sudo bash setup.sh
   ```

3. Answer its questions (sending address, app password, Reoon key, postal address), then sign in to Claude when it asks.

Your passwords and keys are stored only on the server, in `.env` and `sellbird.local.yaml`. Neither file is ever committed.
