part of 'app.dart';

const _syntaxExamples = <({String title, String source, String? resource})>[
  (title: '加粗', source: '[T#B#重要概念]', resource: null),
  (title: '斜体', source: '[T#I#补充说明]', resource: null),
  (title: '下划线', source: '[T#U#关键词]', resource: null),
  (title: '高亮', source: '[T#!!fff59d#重点内容]', resource: null),
  (title: '标题', source: '[P#H1#知识点标题]', resource: null),
  (title: '段落', source: '[P##第一段内容]\n[P##第二段内容]', resource: null),
  (title: '挖空', source: '水的化学式是 [F#1#H₂O]。', resource: null),
  (title: '行内公式', source: r'勾股定理：\(a^2+b^2=c^2\)', resource: null),
  (
    title: '独立公式',
    source: r'\[\int_0^1 x^2\,dx = \frac{1}{3}\]',
    resource: null,
  ),
  (
    title: '单选题',
    source: '一加一等于几？\n[Choice##\n* 二\n- 三\n- 四\n]',
    resource: null,
  ),
  (
    title: '多选题',
    source: '哪些是偶数？\n[Choice#multi#\n* 二\n* 四\n- 三\n]',
    resource: null,
  ),
  (
    title: '选项匹配',
    source: '将数学家与贡献一一对应：\n[Match##\n欧拉 => 欧拉公式\n高斯 => 正态分布\n黎曼 => 黎曼猜想\n]',
    resource: null,
  ),
  (title: '拼写题', source: '“短暂的”对应的英文单词是：\n[Type#ephemeral]', resource: null),
  (
    title: '代码块',
    source: '快速排序的 Python 实现：\n```python\ndef qsort(a):\n    return a if len(a) <= 1 else qsort([x for x in a[1:] if x < a[0]]) + [a[0]] + qsort([x for x in a[1:] if x >= a[0]])\n```',
    resource: null,
  ),
  (
    title: '表格',
    source: '| 算法 | 平均时间复杂度 | 空间复杂度 |\n| --- | :---: | ---: |\n| 快速排序 | O(n log n) | O(log n) |\n| 归并排序 | O(n log n) | O(n) |',
    resource: null,
  ),
  (title: '答案线', source: '问题是什么？\n---\n这里写答案。', resource: null),
  (title: '转义', source: r'普通中括号：\[内容\]', resource: null),
  (title: '图片', source: '[Pic#ID/图片编号#]', resource: 'image'),
  (
    title: '图片遮挡',
    source: '[Mask#ID/图片编号#1:0.1000,0.1500,0.3500,0.1800;2:0.5200,0.4500,0.3600,0.2000]',
    resource: 'mask',
  ),
  (title: '音频', source: '[Audio#ID/音频编号#音频名称]', resource: 'audio'),
  (title: '朗读', source: '[Speak#lang/auto#要朗读的文字]', resource: null),
  (title: '引用卡片', source: '[Ref#ID/卡片编号#显示文字]', resource: 'ref'),
  (title: '卡片引用（Card）', source: '[Card#ID/卡片编号#]', resource: 'card'),
];

class _SyntaxHelpPage extends StatefulWidget {
  const _SyntaxHelpPage({
    required this.store,
    required this.onInsert,
    required this.onResource,
  });
  final AppStore store;
  final ValueChanged<String> onInsert;
  final Future<String?> Function(String kind) onResource;
  @override
  State<_SyntaxHelpPage> createState() => _SyntaxHelpPageState();
}

class _SyntaxHelpPageState extends State<_SyntaxHelpPage> {
  final _code = TextEditingController(text: _syntaxExamples.first.source);
  int _selected = 0;
  bool _busy = false, _hasResource = false;
  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _insert() async {
    final resource = _syntaxExamples[_selected].resource;
    if (resource != null && !_hasResource) {
      setState(() => _busy = true);
      try {
        final markup = await widget.onResource(resource);
        if (mounted && markup != null) {
          setState(() {
            _code.text = markup;
            _hasResource = true;
          });
        }
        if (markup == null) return;
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    } else {
      widget.onInsert(_code.text);
    }
    if (mounted) _toast(context, '已插入到卡片，返回后可继续编辑');
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final canvas = _settingsCanvas(colors);
    return _SettingsDetail(
      title: '交互式语法帮助',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _settingsFootnote(
            context,
            '选择一种语法，修改示例可实时预览；点击插入后写入正在编辑的卡片。图片、音频和引用会先选择真实内容。',
          ),
          const SizedBox(height: 14),
          LiquidGlassGroup(
            child: _HorizontalGlassScroll(
              backgroundColor: canvas,
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  for (var i = 0; i < _syntaxExamples.length; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    _GlassChoice(
                      label: _syntaxExamples[i].title,
                      selected: _selected == i,
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                              _selected = i;
                              _hasResource = false;
                              _code.text = _syntaxExamples[i].source;
                            }),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const _AppearanceHeader('编辑示例', Icons.code_rounded),
          AppFormField(
            TextField(
              controller: _code,
              minLines: 2,
              maxLines: 8,
              readOnly: _busy,
              contextMenuBuilder: glassTextContextMenuBuilder,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: '语法源码'),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _busy ? null : () => _action(context, _insert),
            icon: const Icon(Icons.add_rounded),
            label: Text(
              _busy ? '正在读取…' : '插入${_syntaxExamples[_selected].title}示例',
            ),
          ),
          const _AppearanceHeader('实时预览', Icons.visibility_outlined),
          _AppearanceCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child:
                  _syntaxExamples[_selected].resource != null && !_hasResource
                  ? Text(
                      '点击上方插入按钮，选择实际资源后在这里预览。示例编号不会写入卡片。',
                      style: TextStyle(
                        height: 1.6,
                        color: colors.onSurfaceVariant,
                      ),
                    )
                  : ContentView(
                      key: ValueKey('$_selected:${_code.text}'),
                      source: _code.text,
                      store: widget.store,
                      revealed: true,
                      interactive: true,
                      autoPlay: false,
                    ),
            ),
          ),
          const SizedBox(height: 8),
          _settingsFootnote(
            context,
            '同编号挖空与图片遮挡会按组一起揭晓。选择题与匹配题默认乱序；添加 fixed 参数可保持顺序。示例预览不会影响学习记录。',
          ),
        ],
      ),
    );
  }
}
