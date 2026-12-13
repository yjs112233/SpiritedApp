/// 编辑资料（对应 MP pages/mine/edit）
///
/// 头像 + 昵称编辑。保存仅提交变更项：昵称变了才调 reset/nickname，
/// 换了头像才上传 reset/headimg（返回新头像 base64 回写缓存）。
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../api/user_api.dart';
import '../../core/http_client.dart';
import '../../core/store.dart';
import '../../core/track.dart';
import '../../theme.dart';
import '../../widgets/common.dart';

class ProfileEditPage extends StatefulWidget {
  const ProfileEditPage({super.key});

  @override
  State<ProfileEditPage> createState() => _ProfileEditPageState();
}

class _ProfileEditPageState extends State<ProfileEditPage> {
  final _nameController = TextEditingController();
  bool _saving = false;

  /// 本次新选、尚未上传的头像本地路径（非空则保存时上传）
  String? _pickedAvatarPath;

  @override
  void initState() {
    super.initState();
    final cached = Store.getUserInfo();
    if (cached != null) {
      _nameController.text = cached['nickname']?.toString() ?? '';
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  ImageProvider? _currentAvatar() {
    final head = Store.getUserInfo()?['headImage']?.toString().trim() ?? '';
    if (head.isEmpty) return null;
    if (head.startsWith('http://') || head.startsWith('https://')) return NetworkImage(head);
    var b64 = head;
    if (head.startsWith('data:')) {
      final comma = head.indexOf(',');
      if (comma != -1) b64 = head.substring(comma + 1);
    }
    try {
      return MemoryImage(base64Decode(b64));
    } catch (_) {
      return null;
    }
  }

  /// 当前展示用头像：新选本地文件优先，否则回退缓存头像
  ImageProvider? _displayAvatar() {
    final path = _pickedAvatarPath;
    if (path != null && path.isNotEmpty) return FileImage(File(path));
    return _currentAvatar();
  }

  /// 更换头像：底部面板选「拍照 / 从相册选择」→ image_picker 取图 → 本地预览，
  /// 点击「保存」时由 _saveProfile 走 UserApi.resetHeadimg 上传并回写缓存。
  Future<void> _chooseAvatar() async {
    final choice = await showActionSheet(
      context,
      title: '更换头像',
      actions: const ['拍照', '从相册选择'],
    );
    if (choice == null || !mounted) return;
    try {
      final picked = await ImagePicker().pickImage(
        source: choice == 0 ? ImageSource.camera : ImageSource.gallery,
        maxWidth: 1024,
        maxHeight: 1024,
        imageQuality: 88,
      );
      if (picked == null || !mounted) return;
      setState(() => _pickedAvatarPath = picked.path);
    } catch (_) {
      if (mounted) Toast.show('图片选择失败，请重试');
    }
  }

  Future<void> _saveProfile() async {
    if (_saving) return;
    final nickname = _nameController.text.trim();
    if (nickname.isEmpty) {
      Toast.show('请输入昵称');
      return;
    }
    setState(() => _saving = true);
    LoadingManager.show('保存中...');
    try {
      final cached = Store.getUserInfo() ?? <String, dynamic>{};
      // 1. 昵称变更 → reset/nickname
      if (nickname != cached['nickname']?.toString()) {
        await UserApi.resetNickname(nickname);
        Track.event('账户-修改昵称成功');
      }
      // 2. 头像变更 → reset/headimg 上传；后端返回新头像串则回写，否则刷新用户信息兜底
      String? newHead;
      final pickedPath = _pickedAvatarPath;
      if (pickedPath != null) {
        final res = await UserApi.resetHeadimg(pickedPath);
        if (res.data is String && (res.data as String).isNotEmpty) {
          newHead = res.data as String;
        } else {
          await UserApi.getUserInfo();
          newHead = Store.getUserInfo()?['headImage']?.toString();
        }
        Track.event('账户-修改头像成功');
      }
      // 3. 同步本地缓存（mine 页刷新用缓存先渲染）
      final merged = Map<String, dynamic>.from(cached);
      merged['nickname'] = nickname;
      if (newHead != null && newHead.isNotEmpty) {
        merged['headImage'] = newHead;
      }
      Store.saveUserInfo(merged);
      LoadingManager.hide();
      Toast.show('已保存');
      await Future.delayed(const Duration(milliseconds: 800));
      if (mounted) Navigator.pop(context);
    } catch (e) {
      LoadingManager.hide();
      if (mounted) {
        setState(() => _saving = false);
        Toast.show(e is ApiException ? e.message : '保存失败');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // 头像：有图则只显示图；无图才回退人形占位（避免人形盖在头像图上）
    final avatar = _displayAvatar();
    return Scaffold(
      backgroundColor: AppColors.pageBg,
      appBar: AppBar(title: const Text('编辑资料')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
        children: [
          // 头像
          Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
            ),
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: GestureDetector(
                onTap: _chooseAvatar,
                child: Stack(
                  children: [
                    CircleAvatar(
                      radius: 44,
                      backgroundColor: AppColors.primaryLight,
                      backgroundImage: avatar,
                      // CircleAvatar 断言：backgroundImage 为空时不能带 onBackgroundImageError
                      onBackgroundImageError: avatar == null ? null : (_, __) {},
                      child: avatar == null
                          ? const Icon(Icons.person, size: 48, color: AppColors.primary)
                          : null,
                    ),
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: AppColors.primary,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2),
                        ),
                        child: const Icon(Icons.photo_camera, size: 14, color: Colors.white),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          // 昵称
          Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
            ),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('昵称', style: TextStyle(fontSize: 13, color: AppColors.textSub)),
                const SizedBox(height: 8),
                TextField(
                  controller: _nameController,
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: AppColors.pageBg,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          PrimaryButton(
            text: _saving ? '保存中...' : '保存',
            onTap: _saving ? null : _saveProfile,
          ),
        ],
      ),
    );
  }
}
