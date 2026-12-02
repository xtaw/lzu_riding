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
<img width="2220" height="1250" alt="image" src="https://github.com/user-attachments/assets/e1bed900-c94e-41af-aaf0-400a2505a8db" />

### 扫码查询车辆
仅在 Android 端支持

<img width="2220" height="1250" alt="image" src="https://github.com/user-attachments/assets/968cb247-4d3f-44be-bcc9-4fbb5cf4273a" />

### 根据编号查询车辆
<img width="2220" height="1250" alt="image" src="https://github.com/user-attachments/assets/e6b529d4-d982-408f-8d65-e6c09e5ab227" />

### 开锁骑行
<img width="2220" height="1250" alt="image" src="https://github.com/user-attachments/assets/19005818-e813-4bbd-b94a-774a90ed92c2" />

### 骑行状态栏
<img width="2220" height="1250" alt="image" src="https://github.com/user-attachments/assets/8ebf0453-d781-4313-a50e-a3f5c127dc1d" />

### 重置骑行时长
一键还车并立刻重新开锁，刷新骑行时长，避免超过 15 分钟无法用月卡免单

注：自动重置功能在后台可能无法正常运行（如车辆未在还车区，安卓系统限制后台运行），不建议使用

<img width="705" height="471" alt="image" src="https://github.com/user-attachments/assets/1b9a3724-7a88-473b-a2d7-5ba53e85f0c5" />


### 登录状态导出 / 导入

登录后主界面有一个"复制登录状态"按钮，会把 `accessToken`、`refreshToken`、
`pin`、`deviceId` 打包成 JSON 字符串复制到剪贴板。登录页面有一个"从剪贴板
导入登录状态"按钮，粘贴后直接解析这段 JSON 并写入本地存储，免输验证码直接
进入主界面，方便在另一台设备/另一次安装上复用同一个登录态。
