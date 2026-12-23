# Recall

An iPhone app that remembers conversations for you: names, promises, meetings. You start it with one tap, it writes down what is said in Latvian or English, and afterwards it gives you a recap.

## What it does

- **Listen**: one tap starts it, and it keeps going with the screen locked. "Important" marks a moment.
- **Missed it?**: shows the last 30 seconds to 5 minutes as text, and can sum them up in a sentence.
- **Recap**: summary, decisions, open questions, promises, meetings and people after each session.
- **Promises**: what you owe and what others owe you, with a reminder on the day and a list every morning.
- **Meetings**: suggested from the conversation. You approve each one, and it warns you about clashes.
- **People**: a card for everyone mentioned. Search "architect" when the name is gone.
- **Ask**: questions about all your past conversations.
- **Better Latvian** (optional, 1.1 GB): after you stop, a model trained on Latvian listens again on the phone and corrects the text before the recap. Switch it on in Recall's settings.
- **Send**: the share button on a conversation emails the recap, or passes it to Notes and other apps. You press Send yourself.
- **Siri, Shortcuts and the Action Button**: "Start listening with Recall", "What did I promise in Recall", "Ask Recall", "Remember this with Recall".

## Install from Windows with a free Apple ID

1. Open the **Actions** tab of this repository, choose the newest green run, and download **Recall-iPhone-app**. Unzip it to get `Recall.ipa`.
2. On the PC, install iTunes and iCloud from Apple's website (not from the Microsoft Store), then [Sideloadly](https://sideloadly.io/).
3. Connect the iPhone by cable and tap **Trust**.
4. In Sideloadly, choose `Recall.ipa`, enter your Apple ID and press **Start**. Turn on automatic refresh. Sideloadly is a third-party tool that signs in to Apple with this ID, so many people use a second Apple ID.
5. On the iPhone, trust your Apple ID in **Settings > General > VPN & Device Management**, and turn on **Settings > Privacy & Security > Developer Mode**. The phone restarts.
6. Open Recall on Wi-Fi. The first start of listening downloads about 650 MB of speech models.

Apple makes free installs expire after 7 days. Sideloadly renews them when the PC is on and can see the phone. If it expires, install again over the old app with the same Apple ID and your data stays. Deleting the app deletes the data, so use **Settings > Save a backup** in Recall now and then.

## Update

1. Download **Recall-iPhone-app** from the newest green run and unzip it.
2. Connect the iPhone and install `Recall.ipa` with Sideloadly, using the same Apple ID. Do not delete the old app first.

Your conversations, settings and key stay. The version is at the bottom of Recall's settings.

## Claude API key

Recaps, "Sum it up" and Ask need a key from [platform.claude.com](https://platform.claude.com/) with some credit on it. Paste it in the app only. Set a monthly spending limit there. Listening and "Missed it?" text work without a key.

## Action Button

**Settings > Action Button > Shortcut**, then choose Recall and **Start Listening**.

## Privacy

- Speech becomes text on the iPhone. The audio is deleted once it is written down.
- The text goes to Anthropic's Claude for recaps and answers. Nothing else leaves the phone unless you send it yourself.
- Tell people before you listen. Recording or transcribing people without telling them is illegal in many places.

## Limits

- iOS does not let apps record phone calls. A call pauses listening.
- Latvian recognition makes mistakes. In tests on read speech the live text had 19% of words wrong (37% with cafe noise); with Better Latvian it was 7% (22%). English words inside a Latvian sentence can come out misspelled. Each promise shows the words it came from so you can check it.
- Listening has to be started by you. iOS does not let an app switch the microphone on by itself.

## For developers

`Packages/RecallKit` holds the logic and tests (`swift test`). `Packages/RecallSpeech` wraps [FluidAudio](https://github.com/FluidInference/FluidAudio) and the Parakeet Ultra model. `App` is the SwiftUI app; `xcodegen generate` makes the Xcode project. GitHub Actions builds the unsigned `.ipa` on every push. Add `[screens]` to a commit message to also get simulator screenshots with made-up data.
