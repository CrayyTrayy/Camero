<p align="center">
  <img src="iOS/Camero/Assets.xcassets/AppIcon.appiconset/Camero.png" width="88" alt="Camero">
</p>
<h1 align="center">Camero Studio</h1>
<p align="center"><strong>Камера й мікрофон телефона для Windows</strong><br>iPhone та Android · USB та Wi-Fi · До 4K і 60 кадрів/с на сумісних пристроях</p>
<p align="center">
  <a href="https://github.com/CrayyTrayy/Camero/releases/latest"><strong>Завантажити Camero</strong></a> ·
  <a href="README-UA.md">Інструкція</a> ·
  <a href="https://github.com/CrayyTrayy/Camero/releases">Історія версій</a>
</p>

![Головне вікно Camero Studio у Windows з параметрами камери та кнопкою віддзеркалення](docs/studio.png)

## Встановлення

| Пристрій | Завантаження | Як підключити |
| --- | --- | --- |
| Windows 10/11 x64 | [Інсталятор EXE](https://github.com/CrayyTrayy/Camero/releases/latest/download/Camero-Setup-x64.exe) | Встановіть Camero Studio разом із віртуальною камерою |
| iPhone · iOS 17.4+ | [IPA для AltStore](https://github.com/CrayyTrayy/Camero/releases/latest/download/Camero-unsigned.ipa) | USB із драйверами Apple або локальна мережа Wi-Fi |
| Android 10+ · тестова версія | [Застосунок APK](https://github.com/CrayyTrayy/Camero/releases/latest/download/Camero.apk) | Wi-Fi або [прямий USB через AOA](Android/README-UA.md) |

1. Запустіть Camero на обох пристроях. На iPhone режим **Авто** надає пріоритет кабелю. Для прямого USB з Android потрібен UsbDk на Windows і дозвіл на USB-аксесуар на телефоні. Для USB-модема виберіть Wi-Fi у Camero.
2. На телефоні натисніть **Підключити**, дозвольте доступ до камери й звірте код із ПК. Для передавання відео інтернет не потрібен.
3. У Discord, OBS чи Zoom виберіть **Camero Camera**. Кнопка **↔** у нижній панелі віддзеркалює перегляд і віртуальну камеру.

## Формати залежать від об’єктива

Починаючи з **v1.0.9**, телефон передає список доступних режимів. Спочатку виберіть об’єктив, потім роздільність і частоту кадрів. Якщо основна камера підтримує 4K лише при 30 кадрах/с, у режимі 4K кнопка 60 зникне. Якщо передня камера не підтримує 4K, для неї цієї кнопки не буде.

> [!IMPORTANT]
> Для автоматичного визначення оновіть **обидві програми**. Зі старим застосунком на телефоні доступний режим «Показати вручну». NV12 та RGB24 — формати виходу Windows. На фактичну плавність також впливають освітлення, нагрівання, мережа й навантаження ПК.

## Мікрофон для Discord та OBS

У вкладці **Мікрофон** увімкніть передачу з телефона й віртуальний кабель. Якщо сумісного пристрою немає, натисніть **Встановити VB-CABLE**. Для завантаження стороннього драйвера потрібні інтернет і права адміністратора.

| Вихід із Camero | Вхід у Discord або OBS |
| --- | --- |
| CABLE Input | CABLE Output |
| Speakers (Steam Streaming Microphone) | Microphone (Steam Streaming Microphone) |

<details>
<summary>Показати панель мікрофона</summary>

![Налаштування мікрофона в Camero Studio](docs/microphone.png)

</details>

## Для розробників

| Компонент | Технології | Збірка |
| --- | --- | --- |
| [Windows](Windows) та [віртуальна камера](Native) | WinUI 3, DirectShow, FFmpeg, D3D11VA | [PowerShell](build-windows.ps1) |
| [iPhone](iOS) | SwiftUI, AVFoundation, VideoToolbox | [Xcode та XcodeGen](iOS/build.sh) |
| [Android](Android) | Java, Camera2, MediaCodec | [Android SDK](Android/build.sh) |

[Збірка з вихідного коду](README-UA.md#збірка) · [Зміни](changes) · [Ліцензії залежностей](Native)

