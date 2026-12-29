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
| Windows 10/11 x64 | [Інсталятор EXE](https://github.com/CrayyTrayy/Camero/releases/latest/download/Camero-Setup-x64-UsbDk.exe) | Встановіть Camero Studio разом із віртуальною камерою |
| iPhone · iOS 17.4+ | [IPA для AltStore](https://github.com/CrayyTrayy/Camero/releases/latest/download/Camero-unsigned.ipa) | USB із драйверами Apple або локальна мережа Wi-Fi |
| Android 10+ · тестова версія | [Застосунок APK](https://github.com/CrayyTrayy/Camero/releases/latest/download/Camero.apk) | Wi-Fi або [прямий USB через AOA](Android/README-UA.md) |

### Android через USB

1. Запустіть **Camero-Setup-x64-UsbDk.exe** на ПК та позначте **Android через USB**. Драйвер UsbDk входить до інсталятора. Якщо він уже встановлений, галочки не буде. Перезавантажте ПК, якщо попросять.
2. Установіть **Camero.apk**, розблокуйте телефон і під’єднайте його кабелем із передачею даних. Виберіть **USB** у Camero Studio на ПК.
3. Підтвердьте доступ Camero до USB-аксесуара на Android. Відкрийте Camero, дозвольте доступ до камери, натисніть **Підключити** й звірте код із ПК.

Для прямого з’єднання потрібна підтримка Android Open Accessory. ADB, налагодження USB, USB-модем, Wi-Fi та інтернет не потрібні. [Докладніше про Android](Android/README-UA.md).

### Wi-Fi та iPhone

Для Wi-Fi підключіть телефон і ПК до однієї локальної мережі, виберіть **Wi-Fi** на ПК й натисніть **Підключити** на телефоні. Звірте код. Для iPhone через кабель виберіть **Авто** на обох пристроях і підтвердьте довіру до ПК.

У Discord, OBS чи Zoom виберіть **Camero Camera**. Кнопка **↔** віддзеркалює перегляд і віртуальну камеру.

## Оновлення та діагностика з v1.0.13

Camero перевіряє останній стабільний реліз на GitHub під час запуску. На ПК відкрийте **Налаштування**, на Android прокрутіть екран униз. Можна вимкнути автоперевірку або перевірити вручну. Зупиніть передачу й запис перед встановленням. На Android за потреби дозвольте встановлення з Camero і повторіть оновлення. Для оновлень потрібен інтернет, для передачі відео він не потрібен.

Якщо USB не працює, на ПК виберіть **Підключення → Скопіювати діагностику USB**, а на Android відкрийте **Діагностика USB**. Для перевірки плавності порівняйте запитаний FPS, частоту за мітками сенсора та вихід кодера на телефоні з частотою входу на ПК.

### Номер збірки Windows

З v1.0.14 у налаштуваннях видно номер встановленої збірки. Наприклад, для v1.0.14 збірка 2 оновлює збірку 1. Вища версія програми завжди має пріоритет.

Для повторного випуску EXE в тому самому релізі збільште `WindowsBuild` у `Windows/Camero.csproj`, перезберіть інсталятор і замініть EXE та `SHA256.txt`. Після перевірки файлів змініть у тексті опису релізу службову позначку на відповідний номер, наприклад `<!-- windows-build:2 -->`. Для нового тегу GitHub Actions додає позначку автоматично.

## Формати відео

В оновленій v1.0.13 Android та Windows показують доступні об’єктиви телефона. Якщо збережений об’єктив відсутній, Camero переходить на основну або іншу доступну камеру. Кнопки 720p, 1080p, 4K та 30 і 60 кадрів/с завжди видимі. Якщо телефон не підтримує комбінацію, він може повернутися до сумісного режиму. Фактичну частоту перевіряйте за показником **Захоплення**.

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

