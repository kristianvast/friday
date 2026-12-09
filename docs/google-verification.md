# Google OAuth verification (Friday Mac client)

Project `friday-voice-tvomt`, Desktop client "Friday Mac". Submitted for calendar.events (sensitive) and gmail.readonly + gmail.compose (restricted). Text below is what goes into the Data Access page and the verification form.

## App
Friday is a macOS voice and text assistant. Signing in with Google signs the user in to Friday and, for the services they turn on, connects that account's Google Calendar and Gmail. All Google API calls are made from the user's Mac with a loopback PKCE sign-in; refresh tokens are stored only on the Mac (`secrets.json`, 0600). Calendar is on by default; Gmail is off until the user ticks it at sign-in or turns it on under Dashboard > Connections. Both can be turned off per account, which revokes the token when both are off.

## https://www.googleapis.com/auth/calendar.events
The user asks Friday by voice or chat to book, find, move, rename or delete events, or asks who is in a meeting and where it is. Friday reads the event back and waits for the user's yes before saving, moving, changing guests or deleting. Narrower scopes do not work: `calendar.events.readonly` cannot create or change events, and `calendar.events.owned` cannot change events the user was invited to.

## https://www.googleapis.com/auth/gmail.readonly
The user asks Friday to find and summarise mail ("did Sam reply about the invoice?", "what did the bank send this week?"). Friday searches with Gmail queries and reads the thread the user picks. No narrower scope can search and read message bodies (`gmail.metadata` has no bodies).

## https://www.googleapis.com/auth/gmail.compose
The user asks Friday to reply to a thread or write an email; Friday saves it as a Gmail draft in the thread for the user to review and send in Gmail. Friday never sends mail. `gmail.compose` is the narrowest scope that creates drafts.

## Data handling
Email and calendar content is not stored on any Friday server. When the user asks about an event or email, the parts needed to answer go with the request to the AI model, through Friday Cloud's gateway (a Confidential Space box that forwards to the model and keeps nothing; see SECURITY.md) or the user's own model provider. Data is not used to train models, not sold, not shared, not used for ads. Privacy policy: https://friday.vastveit.dev/privacy/

## Demo video (unlisted YouTube)
1. Friday's onboarding "Sign in with Google" with the Calendar and Gmail boxes; the browser shows Google's consent screen with the client ID in the address bar and the three permissions.
2. Calendar: "book gym tomorrow at 8" (read-back, yes, event appears in Google Calendar), "move it to 9", "delete it".
3. Gmail: "find the latest mail from Sam" (mail_find), "read it" (mail_read), "draft a reply saying Friday works" (draft appears in Gmail Drafts, not sent).
4. Dashboard > Connections: the Calendar and Gmail switches and removing the account.

## Status (2026-12-09)
- vastveit.dev verified in Search Console as kristian@agrointel.no (DNS TXT `google-site-verification=...` on Cloudflare zone vastveit.dev; keep it).
- Branding fields were already right (home https://friday.vastveit.dev/, privacy /privacy/, authorized domains vastveit.dev and friday-voice-tvomt.firebaseapp.com). Google asks to wait 24 hours after domain verification before "Request re-verification".
- Data Access has calendar.events, gmail.readonly and gmail.compose with the justifications above. Still empty: "What features will you use?" (pick Email productivity) and the YouTube demo link.
- The privacy page section "Google account data (Calendar and Gmail)" must be live (scripts/release.sh) before submitting.
- Friday's prompts pass email text to the model through the gateway, so Google may still classify Gmail as server access and ask for a CASA assessment.
