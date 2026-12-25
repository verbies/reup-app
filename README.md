# Reup - Depop Restock Tracker

A personal iOS app for tracking your Depop reselling inventory, sales, and offers.

## How to build the IPA and sideload

### What you need
- A Mac with **Xcode 15+** installed (free from App Store)
- An **Apple ID** (free, no paid developer account needed for sideloading)
- **AltStore** or **SideStore** on your iPhone for sideloading

### Steps

1. **Open the project**: Double-click `Reup.xcodeproj` on your Mac
2. **Sign the app**: In Xcode, select the "Reup" target → Signing & Capabilities → check "Automatically manage signing" → select your Apple ID team
3. **Build the IPA**:
   - Select your iPhone as the destination (or "Any iOS Device" for an IPA)
   - Product → Archive
   - In the Organizer, click "Distribute App" → "Custom" → "Development" → Next → Export
   - This creates a folder with `Reup.ipa`
4. **Sideload**: 
   - **AltStore**: Open AltStore on your iPhone → My Apps → tap + → select the IPA
   - **SideStore**: Same process through SideStore
   - **Direct from Xcode**: Plug in your iPhone, select it in Xcode, hit ▶ Run

### Updating the app
To change themes, layout, or features — edit `Reup/index.html` and rebuild. All the app logic lives in that one file.

### Bundle ID
Default: `com.reup.app` — change this in Xcode if needed.

## Features
- 16 theme colorways (Ember, Midnight, Emerald, Sunset, Luna, Chrome, Acid, Bone, Venom, Dusk, Ocean, Rust, Violet, Neon, Moss, Slate)
- 4 logo variants (Plum, Glow, White, Theme-matched)
- Live Activity-style notification cards with app icon badge
- Repost tracking with quantity management
- Offer and sale monitoring
- Low stock reminders
- Lock Screen preview with grid intensity slider
- iPhone Duo compatible layout
