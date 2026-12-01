# momentaryupdates

## 13.11.2026, Marko, word for word

"please start an agent to work on our version of screen copy. The difference is that the new feature is to have a tabbed interface, so I can switch between different phones easily, and also to have complete sound from my computer to the phone. I don't need to use speaker or microphone on the phone. Everything is coming from my computer. If the phone is on the other side of the planet, I can use it to talk to it through WhatsApp, for example, or whatever. There is no sound difference. Fix the sound now, please, and diagnose things. Make a tabbed interface for screen copy. Our version we call it Mantra Screen Copy. Then open both phones in Mantra Screen Copy, please"

## 13.11.2026, Marko, later the same day (via the coordinator)

"make it now through our connection, through screen copy. We have full volume, but the phone volume should be zero. So my phone doesn't speak somewhere in a distance in the room while I'm not there."

"Adam Audio is the boss": the Mac's default output stays the ADAM D3V; the app never switches the Mac's audio device.

"we are applying sound engineer principles: pre-fader listening. We are listening pre-fader on Mac from the phones also, my version of screen copy will have at the bottom media controls, separate menu, so I can remotely control volume of all remotes, or remotely on the real phone. It doesn't affect at all what we are listening to from the phones. We are doing everything pre-fader"

"mantra screen copy is a Swift application, and it scans the network for all the phones. I can easily connect over cable or Wi-Fi just by clicking on it. We are making a user interface for this great program, but it doesn't have a great user interface. If it's connected with multiple connections, then it's difficult to connect. I need to try different commands and addresses. Our Swift application solves this problem"

## 13.11.2026, Marko, for v3 (via the coordinator)

"First of all, it needs to automatically connect to all available phones. I don't need to press Connect. Second of all, I need immersive view, and that immersive view is full-screen phone only, without anything. When I press Tab on my keyboard when I'm in immersive view, I go to the next phone."

## 13.11.2026, Marko, design correction for v4 (via the coordinator)

"this volume slider in the screen copy of Mantra is the wrong one. It needs to adjust the volume on my phone remotely. That's what we want, and that's it. This control, which is a slider, please make it control the volume on the phone remotely."

"don't make general controls that control all phones. I want it to simply be that when I tap a phone, the controls are attached to that phone ... One-tap controls are attached to that phone. Make things logical and not confusing. What you did is very, very confusing, and I don't need output volume control for the screen copy itself. I just need to control the volume of the whole phone remotely with this slider, and that's it. It can also reflect if I'm changing volume on my phone: the slider will move on my screen copy as well."

## 13.11.2026, Marko, simplify further for v5 (via the coordinator)

"another confirmation thing: you put Back Home apps. What is this? ... I have buttons to control it, so I don't need Back Home apps. I don't need this tab. All tabs sound nothing. I just need one slider to control the volume of the phone remotely, and that's it. The rest of the controls are on screen ... the screen of the phone itself. Nothing to press remotely here. My issue is that my phone is playing sound somewhere in distance. I can control that, and the full volume pre-fader is coming here. Very simple".

## 13.11.2026, Marko, for v6 (via the coordinator)

"I need more controls beside this volume thing. I need to control orientation of the phone: landscape, portrait. That's it".

## 13.11.2026, Marko, sound hijacked (via the coordinator), v9

"He tested the sound on my phone. And he lowered the sound on my phone. And now I lost the control of the sound on my phone ... whatever I'm doing, with volume up or down, my sound is not happening on the phone. Actually the sound from my phone is now hijacked by screen copy and I cannot have sound on two locations which is very bad. Please make the sound pre-fader listening and fader listening two locations."

## 13.11.2026, Marko, landscape does nothing (via the coordinator), v10

"please look at my screen copy: Mantra Portrait Landscape Test. Doesn't pass. I press Landscape. Nothing happening"

## 13.11.2026, Marko, one rotation button (via the coordinator), v16

"Again we are doing the same mistake. Portrait and landscape are two buttons and it can be only one button. Please fix that. And we can also always make a symbol which we did on the application for MPA. The same symbol used here."

## 13.11.2026, Marko, rotate everything (via the coordinator), v18

"The problem with rotating the screen in screen copy mantra is that actual user interface of the screen copy is not rotating. Which is stupid. It's just the picture is rotating. Everything should rotate. Same experience as on a real phone."

## 14.11.2026, Marko, rotation flips back and the Pixel on Wi-Fi is not found, v20

"please work on debugging the screen copy by Mantra The application is very buggy now. I have two connections at the moment. One is cable. Pixel, nothing funny with the cable, and it's there. But I am trying now to change orientation. It's strange. Sometimes it's happening, sometimes it's not happening. Sometimes it changes rotation and then come back to the old rotation. When nothing is connected over ADB or whatever connection to the screen, automatic rotation should be off, so only manual rotation works. Take it off automatically when the connection is there. Also, Pixel phone is on the Wi-Fi, and the screen copy cannot find it. I don't know what you need to work together with Connection Keeper to find this route to Pixel 7, which is on Wi-Fi right now. The connection is Mantra, which is not connected. But is it connected? It is somehow. You need to figure it out, man. How to get to this Pixel 7? Build this now in the app. Bug the app. Stress test the app. All these functions go."

**Status (14.11.2026):** done in v20/v21: Pixel found over Wi-Fi through the app's relay, rotation one press = one turn and held, auto-rotate off while connected and restored on quit. Waiting for Marko's hand test of the rotate button.

## 14.11.2026, Marko, Mac microphone to the phone for TTT (v22)

"we are working on screen copy mantra so it can remotely send audio from the Mac to the phone and back ... I tried to transcribe some of my comments with TTT, and the sound is not heard" then "yes, go ahead and build our custom audio link with TTT".

## 14.11.2026, Marko, icon "scrcpy" in two lines, fix remote sound, live TTT test (v25)

"we are working on screen copy. First of all, rename the icon to be scrcpy In two lines. Fix remote sound. For example, right now I'm going to open my WhatsApp on my own account, where we can type freely without disturbing anybody. Now use DTT Mini to type something using the Adam speaker. Please try that, and if it lands in the message, let me know."

("DTT Mini" = TTT Mini, the TTT keyboard.)

## 14.11.2026, Marko, black icon background (v26)

"screen copy should have a black background in the icon, like other apps with a black background. Please make it."

## 14.11.2026, Marko, BUG: the Mac mic took over a dictation made on the phone itself (Screen Copy v27 + TTT)

"Screen copy is taking the sound from this computer. But when I go to another, for example, I am now in my Pixel phone. I'm typing. I'm trying to record my audio on the Pixel phone, and it's connected to the microphone on the screen copy. I'm not able to write any messages. What a disaster! How can you not predict this? If I'm clicking on my Pixel phone to transcribe a message on my TTT, it should detect that I clicked on the phone, and it should take the microphone from the phone, not from the computer."

**Rule:** the Mac microphone only when he drives that phone from the Mac (its Screen Copy tab in front with Mac input in the last seconds) and the H press came through Screen Copy; a finger on the glass always uses the phone microphone.

## 14.11.2026, Marko, every TTT record button picks the mic like H (finger = phone, Screen Copy click = Mac)

"please update the screen copy. It doesn't work good with TTT. Come on, you found out, and we found out that when I click on Remote, let's say on my Pixel phone, it's going to pick up the speaker from my MacBook Pro. You fix it. But there are more recording buttons in this application. You also have a recording button. It needs to behave the same"

## 14.11.2026, Marko, speaker mute button top right (v29)

"please let's update my application screen copy. Mantra V28 should be V29 I need a speaker in upper right corner, which when I press, become hollow speaker, and that means that any sound from any of attached phones is not coming through. They are all muted."

## 14.11.2026, Marko, addition to v29: a meter at each tab

"and also build a small meter at each step. If sound is coming, I want to see the meter running the same hairline meter we have on the TTT keyboard"

## 14.11.2026, Marko, v30: peak hold at least 10 seconds

"yes, the test is working, and please add one more thing, which is hold and hold. Hold must be long, at least 10 seconds"

## 21.11.2026, Marko, v31: built-in sound recorder per tab

"in the future connect to the virtual pixel using our remote connection app for phones ... Screen copy mantra. Please switch the application and then update code using Microsoft Code Agent so it can record the screen. chord, you build in recorder and on the tab there will be a red dot blinking on the tab at the top it means it's recording the sound and you can after each song you can stop recording pause it rename and go to the next one"

(Dictation: "record the screen. chord" = record the SOUND.)

## 29.11.2026, Marko, v33: NDI output per phone, NDI action button, VOL label

"Every phone existing there, as I'm connecting to it, it will have NDI output. So image and video is there to be sent over NDI. So I can share it through OBS and then stream it online. So NDI output and also action button, when it's green, it means NDI is enabled, NDI disabled down there in action part. And also there is a slider down there which basically controls sound level... It's not labeled. Just put it three letters, v o l ... and then people understand what's going on."

(v34, 29.11.2026, same request: v33 was released and installed, then the NDI sound was measured arriving in bursts; v34 paces it. A new whole number because v33 had left the machine.)

(v35, 29.11.2026, same request: with no receiver connected a source neither decodes nor sends; three sources cost about 37 % of a core for nobody in v34.)

## 29.11.2026, Marko, v36: VOL is the Mac side only, NDI pre-fader at full level

"Now next update is the problem with sound. I want to have independent control of the sound. So sound volume slider on screen copy is not actually changing the volume in the phone itself. It is just how application is receiving audio. In that sense, for example, I can totally put down the volume in my phone so it doesn't produce sound while I'm online and presenting my applications. But on this app Screen Copy, I can hear sound. It's like a pre fader thing... it's not remotely controlling phone. It's momentarily changing the sound level which is sent to the computer speakers or over NDI. And NDI output is again prefader from what is in the app. So if I want to quiet down the app, NDI is still receiving the sound. So I don't have sound from the app and from the NDI... NDI is going pre fader full volume. We don't need to control that volume because I can control it from OBS. So this is the idea: to present my Android application online with the sound and with the image."

## 29.11.2026, Marko, v37: no sound on the computer

"Right now I don't have sound. I play my bells and I don't have sound on the computer. What's going on? Please fix this."

## 1.12.2026, Marko, v39: find the phone over Tailscale and connect over the internet

"also update screen copy mantra so it finds phone over tail scane network and connect to it over internet"
"tail scale network"
