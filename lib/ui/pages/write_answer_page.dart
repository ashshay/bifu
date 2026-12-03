import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:image_picker/image_picker.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../core/html_ast.dart';
import '../../core/zhihu_editor.dart';
import '../../data/account_store.dart';
import '../../data/font_scale.dart';
import '../../data/image_disk_cache.dart';
import '../../data/repo.dart';
import '../font_tuning.dart';
import '../routes.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';
import '../widgets/remote_image.dart';
import '../widgets/rich_content.dart';

/// 知乎问题原生回答编辑器：
/// - 自动检测当前账号是否已回答该问题并载入已有内容进入「编辑回答」模式；
/// - 支持 Markdown 排版、实时原生预览、相册插图直传知乎 OSS、保存草稿与发布；
/// - 支持回答目录开关、评论权限与转载设置。
class WriteAnswerPage extends StatefulWidget {
  const WriteAnswerPage({
    super.key,
    required this.questionId,
    this.questionTitle = '',
    this.existingAnswerId,
  });

  final int questionId;
  final String questionTitle;
  final int? existingAnswerId;

  @override
  State<WriteAnswerPage> createState() => _WriteAnswerPageState();
}

class _WriteAnswerPageState extends State<WriteAnswerPage> {
  final _textCtrl = TextEditingController();
  final _focusNode = FocusNode();
  final _imagePicker = ImagePicker();

  int? _existingAnswerId;
  bool _loadingExisting = false;
  bool _submitting = false;
  bool _savingDraft = false;
  bool _uploadingImage = false;
  bool _previewMode = false;

  bool _tocEnabled = false;
  String _commentPermission = 'all';
  String _reshipmentSettings = 'allowed';
  String _initialSnapshot = '';

  bool get _isEditing => _existingAnswerId != null && _existingAnswerId! > 0;
  bool get _isDirty => _textCtrl.text.trim() != _initialSnapshot.trim();
  bool get _busy => _submitting || _savingDraft || _uploadingImage;

  @override
  void initState() {
    super.initState();
    if (widget.existingAnswerId != null && widget.existingAnswerId! > 0) {
      _existingAnswerId = widget.existingAnswerId;
    }
    unawaited(_detectAndLoadExisting());
  }

  @override
  void dispose() {
    _textCtrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _detectAndLoadExisting() async {
    final accounts = context.read<AccountStore>();
    if (!accounts.isLoggedIn) return;
    final repo = context.read<ZhihuRepo>();
    setState(() => _loadingExisting = true);
    try {
      final answerId =
          _existingAnswerId ?? await repo.fetchMyAnswerId(widget.questionId);
      if (!mounted) return;
      _existingAnswerId = answerId;
      if (answerId != null && answerId > 0 && _textCtrl.text.trim().isEmpty) {
        final editable = await repo.fetchEditableAnswer(answerId);
        if (!mounted) return;
        final md = zhihuHtmlToEditableMarkdown(editable.contentHtml);
        if (_textCtrl.text.trim().isEmpty) {
          _textCtrl.text = md;
          _initialSnapshot = md;
          _tocEnabled = editable.tocEnabled;
        }
      }
    } on Object {
      // 检测已有回答失败时不阻断新建回答
    } finally {
      if (mounted) setState(() => _loadingExisting = false);
    }
  }

  Future<bool> _confirmLeaveIfDirty() async {
    if (!_isDirty || _submitting) return true;
    final ok = await showBifuConfirm(
      context,
      title: '放弃未发布的编辑内容？',
      message: '可以先点左下角「存草稿」将当前内容保存到知乎草稿箱。',
      confirmText: '放弃离开',
      cancelText: '继续编辑',
      destructive: true,
    );
    return ok == true;
  }

  Future<void> _handleBack() async {
    if (await _confirmLeaveIfDirty() && mounted) {
      Navigator.of(context).pop();
    }
  }

  void _insertAtCursor(String snippet) {
    final text = _textCtrl.text;
    final sel = _textCtrl.selection;
    final start = sel.isValid && sel.start >= 0 ? sel.start : text.length;
    final end = sel.isValid && sel.end >= 0 ? sel.end : text.length;
    final next = text.replaceRange(start, end, snippet);
    _textCtrl.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + snippet.length),
    );
  }

  Future<void> _pickAndUploadImage() async {
    if (_busy) return;
    if (!context.read<AccountStore>().isLoggedIn) {
      showBifuToast(context, '请先登录后上传图片');
      return;
    }
    try {
      final picked = await _imagePicker.pickImage(source: ImageSource.gallery);
      if (picked == null || !mounted) return;
      setState(() => _uploadingImage = true);
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      final lowerName = picked.name.toLowerCase();
      final mime = lowerName.endsWith('.png')
          ? 'image/png'
          : lowerName.endsWith('.gif')
          ? 'image/gif'
          : lowerName.endsWith('.webp')
          ? 'image/webp'
          : 'image/jpeg';
      final uploaded = await context.read<ZhihuRepo>().uploadEditorImage(
        bytes: bytes,
        mimeType: mime,
        fileName: picked.name,
      );
      if (!mounted) return;
      // 立即将刚选中的本地图片写入预览缓存，避免私有草稿图床首帧等待或鉴权延迟。
      ImageDiskCache.seed(uploaded.url, bytes);
      if (uploaded.watermarkUrl != null && uploaded.watermarkUrl!.isNotEmpty) {
        ImageDiskCache.seed(uploaded.watermarkUrl!, bytes);
      }
      final metaParts = <String>[
        if (uploaded.width > 0) 'w=${uploaded.width}',
        if (uploaded.height > 0) 'h=${uploaded.height}',
        if (uploaded.watermark != null) 'wm=${uploaded.watermark! ? 1 : 0}',
        if (uploaded.watermark == true &&
            uploaded.watermarkUrl != null &&
            uploaded.watermarkUrl!.isNotEmpty)
          'wmsrc=${uploaded.watermarkUrl}',
      ];
      final titlePart = metaParts.isNotEmpty
          ? ' "zhimg:${metaParts.join(';')}"'
          : '';
      _insertAtCursor('\n![](${uploaded.url}$titlePart)\n');
      showBifuToast(context, '图片已插入');
    } on ZhihuRiskControlException catch (e) {
      if (!mounted) return;
      final ok = await openRiskControlVerify(context, e.redirectUrl);
      if (ok == true && mounted) {
        showBifuToast(context, '安全验证已完成，请重新选择图片');
      }
    } on Object catch (e) {
      if (mounted) {
        showBifuToast(
          context,
          '插入图片失败：${cleanError(e)}',
          level: BannerLevel.error,
        );
      }
    } finally {
      if (mounted) setState(() => _uploadingImage = false);
    }
  }

  Future<void> _saveDraft() async {
    final text = _textCtrl.text.trim();
    if (text.isEmpty) {
      showBifuToast(context, '请先输入回答内容');
      return;
    }
    if (_busy) return;
    if (!context.read<AccountStore>().isLoggedIn) {
      showBifuToast(context, '请先登录后保存草稿');
      return;
    }
    setState(() => _savingDraft = true);
    try {
      final html = compileMarkdownToZhihuHtml(text);
      await context.read<ZhihuRepo>().saveAnswerDraft(
        questionId: widget.questionId,
        contentHtml: html,
        existingAnswerId: _existingAnswerId,
        tocEnabled: _tocEnabled,
        commentPermission: _commentPermission,
        reshipmentSettings: _reshipmentSettings,
      );
      if (!mounted) return;
      _initialSnapshot = text;
      HapticFeedback.selectionClick();
      showBifuToast(context, '草稿已保存到知乎');
    } on ZhihuRiskControlException catch (e) {
      if (!mounted) return;
      final ok = await openRiskControlVerify(context, e.redirectUrl);
      if (ok == true && mounted) unawaited(_saveDraft());
    } on Object catch (e) {
      if (mounted) {
        showBifuToast(
          context,
          '保存草稿失败：${cleanError(e)}',
          level: BannerLevel.error,
        );
      }
    } finally {
      if (mounted) setState(() => _savingDraft = false);
    }
  }

  Future<void> _publish() async {
    final text = _textCtrl.text.trim();
    if (text.isEmpty) {
      showBifuToast(context, '请先输入回答内容');
      return;
    }
    if (_busy) return;
    if (!context.read<AccountStore>().isLoggedIn) {
      showBifuToast(context, '请先登录后发布回答');
      return;
    }
    _focusNode.unfocus();
    setState(() => _submitting = true);
    try {
      final html = compileMarkdownToZhihuHtml(text);
      final answerId = await context.read<ZhihuRepo>().publishAnswer(
        questionId: widget.questionId,
        contentHtml: html,
        existingAnswerId: _existingAnswerId,
        tocEnabled: _tocEnabled,
        commentPermission: _commentPermission,
        reshipmentSettings: _reshipmentSettings,
      );
      if (!mounted) return;
      _initialSnapshot = text;
      HapticFeedback.mediumImpact();
      showBifuToast(context, _isEditing ? '回答已更新' : '回答已发布');
      Navigator.of(context).pop<int>(answerId);
    } on ZhihuRiskControlException catch (e) {
      if (!mounted) return;
      final ok = await openRiskControlVerify(context, e.redirectUrl);
      if (ok == true && mounted) unawaited(_publish());
    } on Object catch (e) {
      if (mounted) {
        showBifuToast(
          context,
          '发布失败：${cleanError(e)}',
          level: BannerLevel.error,
        );
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _openSettingsDialog() async {
    var toc = _tocEnabled;
    var commentPerm = _commentPermission;
    var reship = _reshipmentSettings;
    final confirmed = await showFloatingDialog<bool>(
      context: context,
      child: StatefulBuilder(
        builder: (context, setDialogState) {
          final commentLabel = switch (commentPerm) {
            'nobody' => '关闭评论',
            'need_review' => '评论需筛选',
            _ => '允许所有人评论',
          };
          final reshipLabel = switch (reship) {
            'need_payment' => '付费转载',
            'disallowed' => '禁止转载',
            _ => '允许规范转载',
          };
          return AlertDialog(
            title: '回答发布设置',
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('取消'),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('应用'),
              ),
            ],
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListRow(
                  title: const Text('生成回答目录'),
                  subtitle: const Text('适合带标题的长回答'),
                  trailing: Switch(
                    value: toc,
                    onChanged: (v) => setDialogState(() => toc = v),
                  ),
                ),
                BifuListRow(
                  title: const Text('评论权限'),
                  trailing: Text(commentLabel),
                  onPressed: () async {
                    final picked = await showBifuChoices<String>(
                      context,
                      title: '评论权限',
                      choices: [
                        BifuChoice(
                          value: 'all',
                          label: '允许所有人评论',
                          selected: commentPerm == 'all',
                        ),
                        BifuChoice(
                          value: 'need_review',
                          label: '评论需作者筛选后显示',
                          selected: commentPerm == 'need_review',
                        ),
                        BifuChoice(
                          value: 'nobody',
                          label: '关闭评论',
                          selected: commentPerm == 'nobody',
                        ),
                      ],
                    );
                    if (picked != null) {
                      setDialogState(() => commentPerm = picked);
                    }
                  },
                ),
                BifuListRow(
                  title: const Text('转载设置'),
                  trailing: Text(reshipLabel),
                  onPressed: () async {
                    final picked = await showBifuChoices<String>(
                      context,
                      title: '转载设置',
                      choices: [
                        BifuChoice(
                          value: 'allowed',
                          label: '允许规范转载',
                          selected: reship == 'allowed',
                        ),
                        BifuChoice(
                          value: 'need_payment',
                          label: '付费转载',
                          selected: reship == 'need_payment',
                        ),
                        BifuChoice(
                          value: 'disallowed',
                          label: '禁止转载',
                          selected: reship == 'disallowed',
                        ),
                      ],
                    );
                    if (picked != null) {
                      setDialogState(() => reship = picked);
                    }
                  },
                ),
              ],
            ),
          );
        },
      ),
    );
    if (confirmed == true && mounted) {
      setState(() {
        _tocEnabled = toc;
        _commentPermission = commentPerm;
        _reshipmentSettings = reship;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final title = _loadingExisting
        ? '检测已有回答…'
        : _isEditing
        ? '编辑回答'
        : '写回答';

    return PopScope(
      canPop: !_isDirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_handleBack());
      },
      child: BifuPage(
        title: title,
        resizeToAvoidBottomInset: true,
        leading: BifuBackButton(onPressed: _handleBack),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: _textCtrl,
              builder: (context, value, _) {
                final canSubmit = !_busy && value.text.trim().isNotEmpty;
                return FilledButton(
                  onPressed: canSubmit ? _publish : null,
                  child: _submitting
                      ? const ActivityIndicator(size: 15)
                      : Text(_isEditing ? '更新' : '发布'),
                );
              },
            ),
          ),
        ],
        body: Column(
          children: [
            SizedBox(height: pageTopInset(context)),
            if (widget.questionTitle.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                child: BifuCard(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: SizedBox(
                    width: double.infinity,
                    child: Text(
                      widget.questionTitle.trim(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: context.tuneText(
                        AppTextStyle.subheadline,
                        FontCategory.title,
                        emphasized: true,
                        height: 1.35,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                ),
              ),
            Expanded(
              child: _loadingExisting
                  ? const BifuLoading(label: '正在加载已有回答…')
                  : _previewMode
                  ? _buildPreview(context)
                  : _buildEditor(context),
            ),
            BifuBlurBar(
              child: Container(
                padding: EdgeInsets.fromLTRB(10, 6, 12, bottomInset + 6),
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(
                      color: scheme.outlineVariant.withValues(alpha: 0.4),
                      width: 0.5,
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: _busy ? null : _pickAndUploadImage,
                      tooltip: '插入图片',
                      icon: _uploadingImage
                          ? const ActivityIndicator(size: 16)
                          : GlyphIcon(
                              BifuGlyphs.image,
                              size: 20,
                              color: scheme.onSurface,
                            ),
                    ),
                    IconButton(
                      onPressed: _busy
                          ? null
                          : () {
                              _focusNode.unfocus();
                              setState(() => _previewMode = !_previewMode);
                            },
                      tooltip: _previewMode ? '返回编辑' : '预览排版',
                      icon: GlyphIcon(
                        _previewMode ? BifuGlyphs.edit : BifuGlyphs.eye,
                        size: 20,
                        color: _previewMode
                            ? scheme.primary
                            : scheme.onSurface,
                      ),
                    ),
                    IconButton(
                      onPressed: _busy ? null : _openSettingsDialog,
                      tooltip: '回答设置',
                      icon: GlyphIcon(
                        BifuGlyphs.wrench,
                        size: 19,
                        color: _tocEnabled ||
                                _commentPermission != 'all' ||
                                _reshipmentSettings != 'allowed'
                            ? scheme.primary
                            : scheme.onSurface,
                      ),
                    ),
                    TextButton(
                      onPressed: _busy ? null : _saveDraft,
                      child: _savingDraft
                          ? const ActivityIndicator(size: 14)
                          : const Text('存草稿'),
                    ),
                    const Spacer(),
                    ValueListenableBuilder<TextEditingValue>(
                      valueListenable: _textCtrl,
                      builder: (context, value, _) {
                        final count = value.text.trim().length;
                        return Text(
                          '$count 字',
                          style: AppTextStyle.caption1
                              .of(context)
                              .copyWith(color: scheme.onSurfaceVariant),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static final RegExp _mdImageUrlRe = RegExp(
    r'!\[[^\]]*\]\(([^\s)]+)(?:\s+"[^"]*")?\)',
  );

  List<String> _extractInsertedImageUrls(String text) {
    if (!text.contains('![')) return const [];
    final out = <String>[];
    final seen = <String>{};
    for (final m in _mdImageUrlRe.allMatches(text)) {
      final url = (m.group(1) ?? '').trim();
      if (url.isNotEmpty && seen.add(url)) out.add(url);
    }
    return out;
  }

  Widget _buildEditor(BuildContext context) {
    final scheme = context.colorScheme;
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            child: TextField(
              controller: _textCtrl,
              focusNode: _focusNode,
              enabled: !_submitting,
              keyboardType: TextInputType.multiline,
              minLines: 14,
              maxLines: null,
              style: context.tuneText(
                AppTextStyle.body,
                FontCategory.body,
                height: 1.65,
                color: scheme.onSurface,
              ),
              decoration: InputDecoration.collapsed(
                hintText: '写下你的回答，支持 Markdown 标题、加粗、引用、代码块、公式与插图…',
                hintStyle: AppTextStyle.body
                    .of(context)
                    .copyWith(
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.65),
                    ),
              ),
            ),
          ),
        ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _textCtrl,
          builder: (context, value, _) {
            final urls = _extractInsertedImageUrls(value.text);
            if (urls.isEmpty) return const SizedBox.shrink();
            return Container(
              height: 76,
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(
                    color: scheme.outlineVariant.withValues(alpha: 0.35),
                    width: 0.5,
                  ),
                ),
              ),
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: urls.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, idx) => GestureDetector(
                  onTap: () => openImageViewer(context, urls, idx),
                  child: RemoteImage(
                    url: urls[idx],
                    width: 64,
                    height: 64,
                    maxCacheWidth: 256,
                    radius: BorderRadius.circular(10),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildPreview(BuildContext context) {
    final raw = _textCtrl.text.trim();
    if (raw.isEmpty) {
      return const BifuEmpty(
        title: '暂无可预览内容',
        message: '回到编辑态输入内容后可实时预览排版效果',
        icon: BifuGlyphs.eye,
      );
    }
    final html = compileMarkdownToZhihuHtml(raw);
    final parsed = parseZhihuHtml(html);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      child: BifuCard(
        child: SizedBox(
          width: double.infinity,
          child: RichContentView(
            content: parsed,
            onLinkTap: (url) => openZhihuUrl(context, url),
            onImageTap: (urls, idx) => openImageViewer(context, urls, idx),
          ),
        ),
      ),
    );
  }
}
