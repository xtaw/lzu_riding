# 兰大骑行助手

兰州大学共享电动车非官方客户端，方便学生快速找到最近的车辆并开锁骑行。

暂不支持支付功能，建议开通学生专享骑行月卡使用。

支持 windows, android 双端使用

## 构建初始化

```bash
flutter create --platforms=windows,android .
flutter pub get
```

### Android 权限

`android/` 目录由 `flutter create` 生成，不在本项目压缩包里。若需要手动构建 apk，需要在`android/app/src/main/AndroidManifest.xml` 的 `<manifest>` 标签内加上：

```xml
<uses-permission android:name="android.permission.INTERNET" />
<uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" />
<uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION" />
<uses-permission android:name="android.permission.CAMERA" />
```

## 功能介绍

### 登录账号
<img width="2220" height="1250" alt="image" src="https://github.com/user-attachments/assets/17ec3e55-4f72-4262-af19-a1c068cb076f" />

### 扫描全部车辆
<img width="2220" height="1250" alt="image" src="https://github.com/user-attachments/assets/7aa4d05c-e663-4752-abae-c3ed94255acb" />

### 扫码查询车辆
仅在 Android 端支持

<img width="2220" height="1250" alt="image" src="https://github.com/user-attachments/assets/bcb88bce-84bf-4ab5-9109-a4df0416612b" />

### 根据编号查询车辆
<img width="2220" height="1250" alt="image" src="https://github.com/user-attachments/assets/f1bab068-dfc9-4258-8bef-fe2a96d4a4ba" />

### 开锁骑行
<img width="2220" height="1250" alt="image" src="https://github.com/user-attachments/assets/bb995957-c4f0-4af3-b3e0-1c21b3512c91" />

### 骑行状态栏
<img width="2220" height="1250" alt="image" src="https://github.com/user-attachments/assets/8caf715c-71e9-4725-a069-8cd45d359f0f" />

### 重置骑行时长
一键还车并立刻重新开锁，刷新骑行时长，避免超过 15 分钟无法用月卡免单

注：自动重置功能在后台可能无法正常运行（如车辆未在还车区，安卓系统限制后台运行），不建议使用

<img width="2220" height="1250" alt="image" src="https://github.com/user-attachments/assets/fbe4d922-83de-48c3-afc0-91951f5daf8e" />

### 登录状态导出 / 导入

登录后主界面有一个"复制登录状态"按钮，会把 `accessToken`、`refreshToken`、
`pin`、`deviceId` 打包成 JSON 字符串复制到剪贴板。登录页面有一个"从剪贴板
导入登录状态"按钮，粘贴后直接解析这段 JSON 并写入本地存储，免输验证码直接
进入主界面，方便在另一台设备/另一次安装上复用同一个登录态。
