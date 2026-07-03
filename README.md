<p align='center'>
    <img src="https://capsule-render.vercel.app/api?type=waving&height=300&color=gradient&text=AyoTeam&desc=Smart%20Cart%20Tech%20Report&descAlign=54&descAlignY=62"/>
</p>

## Contributors

| Name | Role |
|------|------|
| Adi | Designer |
| Eldia | Designer |
| Fadil | Coder |
| Pelangi | Coder & Designer |
| Rizky | Coder |

---

## Starting Assumption 🤔

Because our topic is IoT, we first wanted to explore how an iPhone could connect to another device using wireless communication. Before doing research, our assumption was that iPhones could only connect easily with Apple-based IoT products.

After researching, we found that Apple also supports broader IoT standards such as Matter, and that iOS provides frameworks for local device communication. This changed our direction: instead of thinking only about Apple-only IoT products, we decided to challenge ourselves by learning more about device-to-device connection using Apple's frameworks.

Our first candidates were:

- **CoreBluetooth**, because it is a common framework for short-range wireless device communication.
- **NFC**, because it is often used for close-range identification and device interaction.
- **Network framework**, because it supports local peer-to-peer connection and service discovery.

---

## The Exploration Log 🔭

Our exploration focused on finding how we could connect devices in an IoT-style system.

1. **Bluetooth exploration**
   - We tested the idea of using CoreBluetooth for devices communication.
   - It was possible to implement, but the range was limited.
   - We found that if we wanted to control the Bluetooth range, we would need to adjust the environment around the devices, not only the device settings.

2. **NFC research**
   - We researched NFC as another possible way to connect or identify devices/products.
   - We did not continue to implementation because NFC on iOS has platform restrictions.
   - For normal NFC tag reading, iOS provides Core NFC, but deeper Apple Wallet/NFC pass use cases require special Apple entitlements and organization-level registration. Because of that assumption and limitation, we dropped NFC from the prototype direction.

3. **Network framework exploration**
   - We explored Apple's Network framework for local peer-to-peer communication.
   - The result: the device could connect using local peer-to-peer networking and we can specifically define what device should be connected.
   - We also learned that local wireless communication on iOS needs extra handling, especially for permissions, device discovery, pairing, and connection state. It is different from normal client-server networking because the app must find and connect to a nearby device directly.
   
4. **Barcode scanning exploration**
   - We tested barcode scanning using Apple's Vision scanning capability.
   - The scanner worked well and was successfully identified our pre-seeded data.

5. **Core ML exploration**
   - We tried pre-trained models such as **ResNet50** and **MobileNetV2** for image labeling.
   - We found that models for iPhone should use a lightweight format such as **FP16**, because it is more suitable for mobile performance.

---

## What We Tried and Dropped ⚡

### Dropped: CoreBluetooth

We decided to drop CoreBluetooth from the main implementation.

The main reason was that using Bluetooth for our product detection idea would require extra hardware, such as RFID, to identify products placed inside the trolley. Since we only had Apple devices available, continuing with Bluetooth would make the prototype harder to complete without buying additional equipment.

### Dropped: NFC

We also researched NFC, but did not actually implement it. We assumed NFC would create extra platform and account limitations, especially if the idea needed Apple Wallet-style NFC integration. That kind of use case requires special Apple approval/entitlements and may require registering as an organization or approved NFC provider. Because of this, NFC was not practical for our current prototype.

### Kept: Network framework and barcode scanning

We kept the Network framework because it allowed the devices to communicate through peer-to-peer local networking. We also kept barcode scanning because it worked well with the pre-seed data we had prepared.

---

## Real Limitations Hit 🌱

- **Hardware limitation** — We did not have RFID or dedicated IoT hardware, so product detection had to be designed around Apple devices that were already available.
- **NFC limitation** — NFC was not implemented because Apple Wallet-style NFC use cases require special Apple approval/entitlements, and we assumed that would be outside our current student prototype scope.
- **Network complexity** — Peer-to-peer local networking required careful handling of pairing, discovery, and connection state.
- **Mobile ML limitation** — Core ML models need to be lightweight for iPhone use. Larger models are not ideal, so FP16 models such as mobile-friendly ResNet50 or MobileNetV2 variants are better choices.

---

## The Revised Decision ❤️

Our original assumption was that iPhone-based IoT would mostly depend on Apple-only IoT products. After research and testing, we revised our decision.

The final direction is to build the Smart Cart using Apple devices as the prototype hardware:

- Use an **iPad as the cart-side device and barcode scanner**.
- Use the **rear camera** to help detect whether the user puts the correct product into the trolley.
- Use the **Network framework** for peer-to-peer communication between the cart device and the companion app.
- Use **Vision/VisionKit** for barcode scanning and connecting scanned products to pre-seeded SKU data.
- Explore **Core ML** for product validation or detection support using lightweight mobile models.

This decision fits our available hardware better and still supports the IoT goal of connecting devices and sensing product activity.

---

## App Addendum

### Frameworks & Stack

| Layer | Technology |
|-------|------------|
| UI | SwiftUI |
| Local persistence | SwiftData |
| Device networking | Network framework with TCP and Bonjour peer-to-peer discovery |
| Barcode / QR scanning | VisionKit (`DataScannerViewController`) |
| Product detection exploration | Core ML with lightweight FP16 mobile models |

### Privacy

- **Camera** — required for QR pairing, product barcode scanning, and product validation experiments.
- **Local network** — Bonjour discovery and peer-to-peer TCP run locally between devices.
- **Data storage** — cart contents are stored locally through SwiftData.
- **No cloud backend** — the current prototype does not require a cloud server.

---

## Development Conventions

- **Models** folder — data models and persistence only.
- **Views** folder — UI only.
- **Utils** folder — helpers and general-purpose functions.
- Before editing someone else's work, notify them first to avoid git conflicts.