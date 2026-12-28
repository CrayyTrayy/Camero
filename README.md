<p align="center">
  <img src="iOS/Camero/Assets.xcassets/AppIcon.appiconset/Camero.png" width="88" alt="Camero">
</p>
<h1 align="center">Camero</h1>
<p align="center"><strong>Використовуйте iPhone або Android як вебкамеру та мікрофон для Windows.</strong></p>
<p align="center">
  <a href="https://github.com/CrayyTrayy/Camero/releases/latest">Завантажити</a> ·
  <a href="README-UA.md">Windows та iPhone</a> ·
  <a href="Android/README-UA.md">Android</a> ·
  <a href="https://github.com/CrayyTrayy/Camero/releases">Усі версії</a>
</p>

![Camero Studio для Windows. Перегляд, керування камерою та показники потоку](docs/studio.png)

## Початок роботи

Встановіть **Camero Studio** на ПК та застосунок на телефоні. Для передачі відео через локальну мережу не потрібні браузер чи обліковий запис Camero.

| Пристрій | Завантажити | Підключення |
| --- | --- | --- |
| Windows 10/11 x64 | [Інсталятор EXE](https://github.com/CrayyTrayy/Camero/releases/latest/download/Camero-Setup-x64.exe) | Реєструє віртуальну камеру DirectShow |
| iPhone · iOS 17.4+ | [IPA для AltStore](https://github.com/CrayyTrayy/Camero/releases/latest/download/Camero-unsigned.ipa) | USB з драйверами Apple або Wi-Fi |
| Android 10+ · тестова версія | [Встановити APK](https://github.com/CrayyTrayy/Camero/releases/latest/download/Camero.apk) | Wi-Fi або USB-модем |

1. Відкрийте Camero на ПК й телефоні. Для першої перевірки виберіть **1080p · 30 к/с**.
2. На телефоні натисніть **Підключити** та дозвольте доступ до камери. Підтвердьте з’єднання, лише якщо коди на екранах збігаються.
3. В OBS додайте пристрій захоплення відео або відкрийте налаштування відео в Discord. Виберіть **Camero Camera**.

> [!TIP]
> Для Android вибирайте **Wi-Fi** у Windows навіть із кабелем. USB-модем створює локальну мережу. Режим **USB** у Camero Studio призначений для iPhone.

## Керування з ПК

<img align="right" src="docs/microphone.png" width="224" alt="Панель мікрофона Camero Studio">

**Камера.** Вибирайте об’єктив і формат від 720p до 4K. Зберігайте параметри в профілях. Фактичні FPS залежать від камери, мережі та декодера ПК.

**Мікрофон.** Увімкніть «iPhone» та «Кабель» на вкладці мікрофона. Відрегулюйте чутливість, шумовий поріг і гучність. Для передачі в інші програми потрібен встановлений Steam Streaming Microphone або сумісний віртуальний кабель. Прослуховування в навушниках вмикається окремо.

**Запис.** Camero зберігає оригінальне відео H.264 і звук WAV окремими файлами в папці «Відео/Camero».

**Сумісність.** Android поки має менше ручних налаштувань, ніж iPhone. Передачу з фізичного Android-пристрою ще потрібно перевірити. [Можливості й обмеження Android](Android/README-UA.md).

<br clear="right">

## Вихідний код

| Компонент | Технології | Збірка |
| --- | --- | --- |
| [Windows](Windows) та [віртуальна камера](Native) | WinUI 3, C#, C++, DirectShow | [PowerShell](build-windows.ps1) |
| [iPhone](iOS) | SwiftUI, AVFoundation, VideoToolbox | [Xcode та XcodeGen](iOS/build.sh) |
| [Android](Android) | Java, Camera2, MediaCodec | [Android SDK](Android/build.sh) |

[Інструкція зі збірки](README-UA.md#збірка) · [Історія змін](changes) · [Ліцензії залежностей](Native)