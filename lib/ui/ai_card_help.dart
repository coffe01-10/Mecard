part of 'app.dart';

class _AiCardHelpPage extends StatefulWidget {
  const _AiCardHelpPage();

  @override
  State<_AiCardHelpPage> createState() => _AiCardHelpPageState();
}

class _AiCardHelpPageState extends State<_AiCardHelpPage> {
  /// `'text'`：免代码直接输出 Mecard 原生源码（含全套互动题型与朗读）；
  /// `'markdown'`：免代码输出结构化 Markdown 笔记（支持自动分章节、打标签与增量同步）；
  /// `'apkg'`：使用 Python genanki 生成可下载的 `.apkg` 牌组包（适合带图片/音频资料）。
  String _mode = 'text';

  static const _textSteps = [
    (
      icon: Icons.chat_bubble_outline_rounded,
      title: '1 · 发送资料给任意 AI',
      detail: '无需代码沙盒或插件，打开任意聊天 AI，粘贴下方「Mecard 原生文本制卡提示词」，再附上教材、笔记、PDF、错题或文章。只发送你愿意交给该工具处理的资料。',
    ),
    (
      icon: Icons.content_copy_rounded,
      title: '2 · 复制生成的卡片源码',
      detail: 'AI 会输出用 ===CARD=== 分隔的纯文本卡片源码，原生支持问答、带提示分组挖空、公式内挖空、单/多选 [Choice#...]、匹配 [Match##...]、拼写 [Type#...]、朗读 [Speak#...]、Markdown 排版、语法高亮代码块与表格，直接一键复制即可。',
    ),
    (
      icon: Icons.preview_outlined,
      title: '3 · 粘贴到「导入 → 文本」预览',
      detail: '在牌组页点“导入”，选择“文本”（保持“卡片语法”模式），分隔行填写 ===CARD===，粘贴内容后即可逐卡预览排版、交互题型、公式与朗读，排除不需要的条目再导入。',
    ),
    (
      icon: Icons.playlist_add_check_rounded,
      title: '4 · 加入学习计划或继续加工',
      detail: '导入后，在牌组内可按需将多组挖空拆分为子卡、生成反向卡，或对标注待补图的卡片拍照裁切矫正补图；勾选需要背诵的卡片点“加入计划”，即可到“今日”按 FSRS-6 节奏学习。',
    ),
  ];

  static const _markdownSteps = [
    (
      icon: Icons.chat_bubble_outline_rounded,
      title: '1 · 发送长资料给任意 AI',
      detail: '适合教材、讲义、整章笔记或 Obsidian 工作流。粘贴下方「Markdown 笔记制卡提示词」并附上资料，可补充期望的牌组名、章节粒度与标签体系。',
    ),
    (
      icon: Icons.article_outlined,
      title: '2 · 复制文本或保存为 .md 文件',
      detail: 'AI 会输出带 YAML 元信息、# / ## 章节标题、#标签 与 ===CARD=== 分隔的标准 Markdown 笔记，支持问答、带提示挖空、公式、代码块与表格。可直接复制，也可存为 .md 文件放进本地笔记目录。',
    ),
    (
      icon: Icons.preview_outlined,
      title: '3 · 粘贴或选择文件到「导入 → Markdown」',
      detail: '在牌组页点“导入”，切换到“Markdown”，粘贴文本或选择 .md 文件（桌面与移动端还支持绑定文件夹批量同步）。Mecard 会自动按标题生成章节并提取标签，再次修改同一笔记时可无损增量更新。',
    ),
    (
      icon: Icons.playlist_add_check_rounded,
      title: '4 · 加入学习计划',
      detail: '预览确认章节、标签与卡片效果后完成导入，再勾选需要学习的卡片点“加入计划”，到“今日”开始按 FSRS-6 节奏背诵。',
    ),
  ];

  static const _apkgSteps = [
    (
      icon: Icons.upload_file_outlined,
      title: '1 · 发送含图/音频资料给支持代码的 AI',
      detail: '打开具备代码执行与文件下载能力的 AI 工具，粘贴下方「.apkg 制卡提示词」，再附上 PDF、图片、幻灯片、音频或题库。可以补充学习目标、学习水平、内容范围和牌组名称。',
    ),
    (
      icon: Icons.download_outlined,
      title: '2 · 下载 .apkg 牌组包',
      detail: '让 AI 运行脚本打包并给出可下载的 .apkg 文件（包含真实媒体文件与嵌套子牌组）。把普通文本或 ZIP 改名为 .apkg 后缀无法导入。',
    ),
    (
      icon: Icons.preview_outlined,
      title: '3 · 选择文件到「导入 → Anki」预览',
      detail: '在牌组页打开“导入”，切换到“Anki”，选择 .apkg 文件。Mecard 会自动转换公式、多图并排、图片遮挡、音频/TTS、子牌组章节与标签，预览无误后确认目标牌组导入。',
    ),
    (
      icon: Icons.playlist_add_check_rounded,
      title: '4 · 加入学习计划',
      detail: '导入后，在牌组内勾选需要学习的卡片并点击“加入计划”，然后到“今日”开始学习。挖空笔记默认合并为分组挖空卡，导入后可按需拆分为独立子卡（同源兄弟卡默认同日搁置）。',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (
      prompt,
      steps,
      intro,
      copyButtonLabel,
      copyToast,
      detailTitle,
      detailSection,
    ) = switch (_mode) {
      'markdown' => (
        _aiMarkdownCardPrompt,
        _markdownSteps,
        '适合长教材、分章讲义与 Obsidian 笔记：免代码直接输出结构化 Markdown，导入时自动按标题分章节、提取标签，并支持后续增量同步更新且保留记忆进度。',
        '复制 Markdown 制卡提示词',
        '已复制 Markdown 制卡提示词',
        'Markdown 制卡提示词',
        'Mecard Markdown / Obsidian 制卡提示词',
      ),
      'apkg' => (
        _aiCardPrompt,
        _apkgSteps,
        '适合含图片、多图并排、图片遮挡或音频的资料：交由支持运行 Python 代码的 AI 生成 .apkg 牌组包，支持嵌套子牌组章节、标签与离线 TTS 朗读转换。',
        '复制 .apkg 制卡提示词',
        '已复制 .apkg 制卡提示词',
        'APKG 制卡提示词',
        '通用 APKG 制卡提示词（兼容 Mecard）',
      ),
      _ => (
        _aiTextCardPrompt,
        _textSteps,
        '推荐在任意聊天 AI 中使用：无需运行代码，直接输出 Mecard 原生源码，完整支持 Markdown 排版、带提示与公式内挖空、单/多选、匹配、拼写、TTS 朗读、高亮代码块与对比表格。',
        '复制原生文本提示词',
        '已复制 Mecard 原生文本制卡提示词',
        'Mecard 原生文本制卡提示词',
        'Mecard 原生文本制卡提示词（全互动语法）',
      ),
    };

    return _SettingsDetail(
      title: 'AI 制卡说明',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _AppearanceHeader('选择制卡方式', Icons.auto_awesome_outlined),
          _GlassSegments<String>(
            options: const {
              'text': '原生文本',
              'markdown': 'Markdown',
              'apkg': '.apkg 包',
            },
            value: _mode,
            stretch: true,
            onChanged: (value) => setState(() => _mode = value),
          ),
          const SizedBox(height: 14),
          _AppearanceCard(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Text(intro, style: const TextStyle(height: 1.8)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: FilledButton.icon(
              onPressed: () => _action(context, () async {
                await Clipboard.setData(ClipboardData(text: prompt));
                if (context.mounted) _toast(context, copyToast);
              }),
              icon: const Icon(Icons.copy_rounded),
              label: Text(copyButtonLabel),
            ),
          ),
          _supportPageTile(
            Icons.description_outlined,
            '查看完整提示词',
            _InformationPage(
              title: detailTitle,
              sections: [(detailSection, prompt)],
              copyText: prompt,
              copyLabel: copyToast,
            ),
            radius: const BorderRadius.all(Radius.circular(24)),
          ),
          const _AppearanceHeader('操作步骤', Icons.format_list_numbered_rounded),
          _AppearanceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < steps.length; i++) ...[
                  if (i > 0) _settingsDivider,
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              steps[i].icon,
                              size: 18,
                              color: colors.primary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                steps[i].title,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          steps[i].detail,
                          style: TextStyle(
                            fontSize: 14,
                            height: 1.7,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

const _aiTextCardPrompt = r'''你是一名专业的学习资料整理与 Mecard 记忆卡制作助手。请阅读我提供的资料，直接输出符合 Mecard 原生卡片语法的纯文本结果（不要运行脚本，也不要输出多余开场白或结束语），方便我一键复制粘贴到 Mecard 的「导入 → 文本（卡片语法）」中预览并导入。

【可选配置】
学习目标：兼顾概念理解、辨析应用与长期记忆。
输出语言：默认中文；外语学习保留必要原文、音标与例句。
卡片数量：按知识点自然拆分，不凑数，不遗漏关键条件与细节。

一、输出结构与防错规范（严格遵守）

1. 每张卡片之间使用独占一行的 `===CARD===` 分隔（首张卡前、末张卡后不加分隔行）。
2. 每张卡片内部最多只允许一个独占一行的 `---`，专用于分隔题面与答案/解析（严禁用 `---` 画装饰分割线；纯挖空卡如无需背面解析可省略 `---`）。
3. 整批卡片直接放在单个纯文本代码块中输出，便于一键复制；如果卡片内包含三个反引号代码块，最外层请改用四个反引号包裹，避免提前闭合。
4. 仅依据我提供的资料制卡，不编造事实、数字、公式或出处；看不清、缺失条件或存疑的内容明确标出“待核实”。
5. 互动题型（`[Choice#...]`、`[Match##...]`、`[Type#...]`）必须放在题面（`---` 之前）才会触发作答与自动评判，解析写在 `---` 之后。
6. 严禁编造不存在的媒体或引用 ID（如 `[Pic#ID/...#]`、`[Mask#...]`、`[Audio#...]`、`[Ref#...]`）。若题目必须看原图作答，请在题面标注 `（待补插原图：简要说明图内容）`，方便导入后在 Mecard 内拍照裁切或补图。

二、Mecard 原生语法速查（直接支持标准 Markdown + 专属互动语法）

1. 基础排版（原生支持 Markdown，优先使用，比手写标签更稳妥）：
   - 标题：`# 标题` ～ `#### 小标题`
   - 列表与引用：`- 无序项`、`1. 有序项`（支持 2 空格缩进嵌套）、`> 易错提醒或原句`
   - 行内样式：`**加粗**`、`*斜体*`、`~~删除线~~`、`==视觉高亮==`、`` `行内代码` ``、`[文字](https://...)`
   - 进阶文字扩展（按需使用）：下划线 `[T#U#关键句]`、上下标 `H[T#down#2]O` / `x[T#up#2]`、彩色警示 `[T#!e53935#注意]`

2. 问答卡：
   ### 主动回忆（Active Recall）
   为什么主动回忆比重复阅读更能提升长期记忆？
   ---
   主动提取会强化记忆检索路径，并暴露真实薄弱点。
   - **适用时机**：学完概念后先合书复述，再核对原文
   > 易错：反复划线或看懂解析并不等于真正记住。

3. 分组挖空卡（同编号一起揭晓；强烈推荐在易多解处加简短提示）：
   - 原生写法：`[F#1#答案]` 或带提示 `[F#1,hint/提示词#答案]`
   - Anki 写法：`{{c1::答案}}` 或带提示 `{{c1::答案::提示词}}`（完全等效）
   示例：
   水的化学式是 [F#1,hint/化学式#H[T#down#2]O]，标准大气压下沸点为 [F#2,hint/温度#100℃]。
   ---
   记忆线索：同编号一起揭晓，不同编号按组依次揭晓；导入后也可在牌组内一键拆分为独立子卡。

4. 数学与化学公式（统一用 `$...$` 与 `$$...$$`，支持公式内挖空）：
   - 行内公式：`$a^2 + b^2 = c^2$`（首尾 `$` 内侧不留空格、不跨行；同段若多次出现字面美元符号请写成 `\$`）
   - 独立公式：
     $$
     \int_a^b f(x)\,dx = F(b) - F(a)
     $$
   - 支持 `aligned`、`cases`、`pmatrix` / `bmatrix`、化学式 `\ce{2H2 + O2 -> 2H2O}` 与物理单位 `\pu{9.8 m/s^2}`。
   - 公式内直接挖空请用 `{{c1::表达式}}` 或 `{{c1::表达式::提示}}`，例如：`$$E = {{c1::mc^2::质能项}}$$`。

5. 单选题 / 多选题（默认乱序；`* ` 为正确项，`- ` 为干扰项；闭合 `]` 独占一行）：
   - 单选必须用 `[Choice##` 且**有且仅有 1 个** `* ` 项；
   - 多选必须加 `multi`（`[Choice#multi#`），至少 2 个选项且至少 1 个 `* ` 项；
   - 需保持选项顺序时加 `fixed`（如 `[Choice#fixed#` 或 `[Choice#fixed,multi#`）。
   示例：
   以下哪些属于哺乳动物？
   [Choice#multi#
   * 鲸
   * 蝙蝠
   - 鲨鱼
   - 企鹅
   ]
   ---
   鲸和蝙蝠均胎生哺乳；鲨鱼为软骨鱼类，企鹅为鸟类。

6. 选项匹配题（默认打乱右侧顺序，固定顺序加 `fixed`；每行 `左侧 => 右侧`，至少 2 组，建议 3–5 组）：
   将以下学习策略与核心机制配对：
   [Match##
   主动回忆 => 不看答案主动从记忆中提取
   间隔重复 => 在遗忘临界点前安排复习
   交错练习 => 混合不同主题或题型交替训练
   ]
   ---
   三者结合时，比单次集中刷题更能提升迁移与应用能力。

7. 拼写 / 默写题（自动字符级 Diff 标红；多等价答案用 `|` 分隔）：
   - 简写：`[Type#ephemeral]` 或 `[Type#colour|color]`
   - 带提示 / 区分大小写：`[Type#hint/英文拼写#ephemeral]`、`[Type#hint/化学式,case#NaCl]`
   - 注意：若答案本身含 `#`（如 `C#`），请写成 `[Type##C#]`。
   示例：
   “短暂的；转瞬即逝的”对应的英文单词：
   [Type#hint/英文单词#ephemeral]
   ---
   例句：The beauty of cherry blossoms is ephemeral.

8. 离线 TTS 语音朗读（仅在外语单词、例句、听写或读音辨析卡中添加，普通中文概念卡不要加）：
   - 格式：`[Speak#lang/语言代码#要朗读的文字]`，可选 `,speed/0.85` 调整语速。
   - 常用语言代码：`lang/en-US`、`lang/en-GB`、`lang/ja-JP`、`lang/ko-KR`、`lang/fr-FR`、`lang/de-DE`、`lang/es-ES`、`lang/zh-CN`、`lang/auto`。
   示例：
   [Speak#lang/en-US#ephemeral]
   写出该词的中文含义与常见搭配。
   ---
   短暂的；转瞬即逝的。
   [Speak#lang/en-US,speed/0.9#Fame in the digital age is often ephemeral.]

9. 代码块与对比表格（适合计算机与理工科）：
   - 围栏代码块务必标注语言以触发语法高亮（如 `python`、`dart`、`js`、`ts`、`java`、`cpp`、`c`、`go`、`rust`、`sql`、`json`、`bash`、`html`、`css`），代码块内无需转义中括号。
   - 对比表格使用标准 Markdown 管道语法（至少 2 列，如 `| 维度 | A | B |` + `| --- | :---: | ---: |`），单元格内支持行内样式、公式与挖空。
   - **表格避坑**：单元格内严禁出现未转义的裸 `|`，否则会切列；公式内绝对值请用 `\lvert x \rvert`，条件概率请用 `\mid`，普通竖线写成 `\|`。

10. 普通中括号转义：
    普通文字如 `[1]`、数组 `a[i]` 通常直接书写即可；仅当可能误触发 `[标签#...#...]` 或 `[文字](https://...)` 时写成 `\[` 和 `\]`。

三、卡片设计原则

1. 原子化与独立性：每张卡聚焦一个明确问题，写清对象与前提条件，不依赖上下文或“上述内容”，题面不泄露答案。
2. 题型克制匹配：以问答卡和带提示挖空卡为主；易混概念辨析用 `[Choice#...]` 或 `[Match##...]`，精准拼写/默写用 `[Type#...]`，外语听读才加 `[Speak#...]`，不为了花哨强行堆砌。
3. 精准完整：保留准确数字、单位、正负号、符号、边界条件与例外情况；内容较多时完整输出，严禁使用“其余略”截断。

下面是需要整理成 Mecard 卡片的资料：
【在这里粘贴资料，或读取我附上的文件】''';

const _aiMarkdownCardPrompt = r'''你是一名专业的学习资料整理与 Mecard Markdown 笔记制卡助手。请阅读我提供的资料，直接输出一份结构清晰、可直接粘贴或保存为 `.md` 导入 Mecard「导入 → Markdown」的标准化笔记（不要运行脚本，也不要输出多余解释）。

【可选配置】
牌组标题：根据资料主题命名。
全局标签：1–3 个核心学科或主题标签。
章节结构：按资料的自然章节与子主题分层（2–3 级即可，不要过碎）。
输出语言：默认中文；外语学习保留必要原文与例句。
卡片数量：按知识点自然拆分，不凑数，不遗漏关键细节。

一、输出格式规范（严格对齐 Mecard Markdown 解析器）

1. 文档顶部添加 YAML frontmatter，用于自动命名牌组并附加全局标签：
   ---
   title: 牌组名称
   tags: [主题标签1, 主题标签2]
   ---
2. 使用 Markdown 标题组织章节层级（`# 一级章节`、`## 二级章节`、`### 三级章节`），Mecard 会自动将标题路径映射为卡片章节（例如 `第一章 / 核心定理`）。
3. 卡片之间统一使用独占一行的 `===CARD===` 分隔；同一张卡片内最多使用一个独占一行的 `---` 分隔题面与答案/解析（严禁用 `---` 做装饰线）。
4. 卡片级标签写在卡片末尾独立一行（例如 `#高频 #易错` 或嵌套 `#学科/子主题`），Mecard 会自动提取并隐藏该标签行。
5. 如需支持后续持续修改并无损增量同步（保留学习进度），可在每张卡片第一行添加简短唯一锚点注释：`<!-- mecard-id: ch1-01 -->`。
6. 整份笔记直接放在单个 Markdown 代码块中输出（若内含三个反引号代码块，最外层请改用四个反引号包裹，避免提前闭合）。
7. 仅依据我提供的资料制卡，不编造事实、公式或页码；模糊或存疑处标注“待核实”。

二、Markdown 制卡语法与避坑要点

1. **严禁使用 Mecard 方括号互动标签**：Markdown 导入模式会自动转义方括号，因此本模式**不要写** `[Choice#...]`、`[Match##...]`、`[Type#...]`、`[Speak#...]`、`[F#...]`、`[T#...]`。若需要单多选、匹配、拼写或 TTS 朗读，请改用「原生文本」模式。
2. **挖空统一用 `{{c1::答案}}` 或 `{{c1::答案::提示}}`**：
   - 同组编号一起揭晓，不同编号分步揭晓；建议在易多解处加上简短提示词。
   - **重要避坑**：Markdown 导入默认会将 `==内容==` 也识别为挖空，因此普通文字强调请一律使用 `**加粗**` 或 `*斜体*`，不要把 `==...==` 当作普通高亮！
3. **防止误拆卡**：
   - 每张卡内部尽量保持紧凑，不要在答案解析中出现单行 ` :: `（双冒号问答符）或多余挖空，避免被拆成额外卡片。
   - 如某章节下只有 1 张包含多段列表/表格的卡片，请在 `---` 后的答案部分避免插入无关空行。
4. **排版、公式、代码与表格**：
   - 支持 `**加粗**`、`*斜体*`、`` `行内代码` ``、`- 无序列表`、`1. 有序列表`、`> 引用块`。
   - 行内公式用 `$...$`（内侧不留空格、不跨行），独立公式用 `$$...$$`；支持 `aligned`、`cases`、`pmatrix`、化学式 `\ce{...}` 与物理单位 `\pu{...}`，也支持公式内 `{{c1::表达式::提示}}` 挖空。同段多次出现字面美元符号请写成 `\$`。
   - 代码块务必标注语言（如 `python`、`cpp`、`sql`）以启用语法高亮。
   - 对比表格使用标准管道表格（至少 2 列），单元格内避免裸 `|`（请改用 `\lvert \rvert`、`\mid` 或 `\|`）。
5. **图片处理**：不要虚构本地图片路径或远程图链；必须看图作答的题目请在题面注明 `（待补插原图：简要说明）`。

三、标准输出示例

---
title: 高等数学 · 积分核心
tags: [数学, 微积分]
---

# 第一章 定积分
## 1.1 基本公式

<!-- mecard-id: calc-01 -->
牛顿—莱布尼茨公式成立的充分条件与表达式是什么？
---
若 $f(x)$ 在闭区间 $[a, b]$ 上连续，且 $F(x)$ 是 $f(x)$ 的一个原函数，则：
$$
\int_a^b f(x)\,dx = F(b) - F(a)
$$
- **易错提醒**：被积函数在积分区间内存在无穷间断点时不能直接套用。
#必考 #微积分/公式

===CARD===

<!-- mecard-id: calc-02 -->
变上限积分 $\Phi(x) = \int_a^x f(t)\,dt$ 在 $f$ 连续时满足 $\Phi'(x) = {{c1::f(x)::导数结果}}$；若上限变为 $g(x)$，则导数为 ${{c2::f(g(x)) \cdot g'(x)::链式法则}}$。
---
复合函数求导时别漏乘上限函数的导数 $g'(x)$。
#高频

下面是需要整理成 Mecard Markdown 笔记的资料：
【在这里粘贴资料，或读取我附上的文件】''';

const _aiCardPrompt = r'''你是一名专业的学习资料整理与 Anki / Mecard 制卡助手。请阅读我提供的资料，将其中值得学习的知识整理成高质量记忆卡片，最终生成可下载的 `.apkg` 牌组文件，用于导入 Mecard 或 Anki。

【可选配置】
牌组名称：根据资料主题命名。
学习目标：默认兼顾理解、应用与长期记忆。
学习者水平：根据资料判断。
内容范围：默认处理全部可读取资料。
输出语言：默认中文，外语学习保留必要原文。
卡片数量：根据知识点决定，不设固定数量，不凑数。

一、资料处理

1. 处理我提供的教材、PDF、图片、笔记、文章、表格、题库、代码、音视频转写等资料，根据内容选择合适的制卡方式。
2. 先识别资料结构、章节和知识关系，再提取核心概念、原理、条件、方法、公式、步骤、例外及易混点。
3. 只根据实际读取到的内容制卡。无法访问的链接、模糊文字、缺失条件和无法确定的答案，不得猜测。
4. 扫描资料特别注意负号、上下标、单位、公式及表格行列关系。识别不清且影响答案的内容列为待核实。
5. 合并重复知识，保留重要限制条件。遇到矛盾时注明不同版本、条件或观点，不能擅自给出唯一结论。
6. 默认不自行联网扩充知识。必要的解释必须有资料依据；自拟例子应明确标注。
7. 原文是观点、假说或案例结论时，保留其归属和适用范围，不改写成普遍事实。
8. 目录、广告、页眉页脚和无关内容不单独制卡。

二、卡片设计

1. 每张卡片主要检验一个明确的学习目标，避免把整段资料复制到答案里。
2. 问题必须能独立理解，写清对象和必要条件，不依赖原文、相邻卡片或“上述内容”。
3. 题面不泄露答案。答案先直接回答，再按需补充简短解释、适用条件或易错提醒。
4. 长列表合理拆分；需要记忆整体结构时，可以另做一张概览卡。
5. 在资料支持的前提下，兼顾定义、区别、原因、应用、判断和例外，不机械套用所有题型。
6. 保留准确的数字、日期、单位、公式、专有名词及限制条件。
7. 相同知识不反复换问法制卡。反向卡只在反向回忆有独立价值时添加。
8. 有可靠定位信息时，在答案底部附简短来源；不能编造页码、章节或时间点。

三、不同资料的处理方式

- 教材与理论：概念、关系、机制、条件及应用。
- 外语：具体义项、搭配、语境和易混用法，多义项合理拆分；需要听读时可加 TTS 指令或真实音频。
- 数学与理工：公式含义、符号、适用条件、关键推导及解题方法。
- 题目与错题：完整的必要题干、关键步骤、答案和错误原因。
- 流程与操作：使用情境、步骤顺序、判断分支和常见错误。
- 表格与数据：保持对应关系、单位和统计口径，提取重要对比。
- 代码：保留语言、必要语境和缩进，围绕行为、机制及错误原因制卡。
- 图像：能够准确转述的内容可以文字制卡；必须看图才能作答的卡片应裁切清晰后嵌入对应图片；需要对照多张图时可连续放入同面（Mecard 会自动并排自适应展示）。

默认使用问答卡；适合原句、术语、关键条件或公式填空记忆时使用挖空卡。不要为了形式丰富强行混用。

四、APKG 文件与 Mecard 深度兼容要求

1. 最终产物必须是真正的 Anki `.apkg` 牌组包，能够直接导入，不能仅把 TXT、CSV、JSON 或普通 ZIP 改名为 `.apkg`。
2. 优先使用 Python 的 `genanki` 库生成，或使用环境中已有的可靠 Anki 打包工具；为不同牌组与模型分配稳定的随机正整数 ID。
3. 使用标准问答模型和标准 Cloze 模型，避免依赖插件、自定义 JavaScript、远程字体/接口或特殊交互模板。**不要使用 `{{type:字段}}` 输入过滤器**（Mecard 导入 `.apkg` 时会忽略该过滤器）。
4. 问答模型建议包含 `Front`（问题）、`Back`（答案与必要解释）、`Source`（来源，未知则留空）；答案模板先渲染 `{{FrontSide}}<hr id=answer>{{Back}}`，再在 `{{#Source}}...{{/Source}}` 非空时展示来源。
5. Cloze 模型使用 Anki 标准 `{{c1::答案}}` 或带提示 `{{c1::答案::提示}}` 语法；需要一起揭晓的空使用相同编号，补充解释和来源放在背面 `Extra` 字段。导入 Mecard 后默认合并为分组挖空卡，且支持按需拆分子卡与兄弟卡搁置。
6. 使用 `主牌组::一级章节::二级章节` 建立适度层级的嵌套子牌组，并添加简洁主题标签（不含空格）。Mecard 导入时会自动把相对子牌组路径映射为章节并保留标签；层级适度，不为每张卡建一个子牌组。
7. 正文使用简单、有效的 HTML 排版（`<p>`、`<ul>`/`<ol>`/`<li>`、`<b>`/`<i>`/`<u>`/`<mark>`/`<sup>`/`<sub>`、`<blockquote>`、`<pre><code>`），正确转义 HTML 特殊字符（`<`、`>`、`&`）；不要把原始 Markdown 符号直接当作最终 HTML。
8. **表格与移动端排版**：避免复杂多列 HTML `<table>`（导入转换时会展平单元格文本），概念对比请改用清晰的分点列表或简洁分行条目；避免固定宽度与过多内联样式。
9. 数学与化学公式使用 MathJax 格式：行内公式用 `\(...\)`，独立公式用 `\[...\]`；支持标准 LaTeX、`aligned`、`cases`、`pmatrix`、化学式 `\ce{...}` 与单位 `\pu{...}`，不依赖外部公式图片服务。
10. 媒体与语音：
    - 图片用 `<img src="文件名">` 引用，录音用 `[sound:文件名]` 引用，对应文件必须真实打包进 `.apkg` 媒体列表（不得使用本地绝对路径、外链或占位图）。
    - 外语、听写或发音卡可在模板或字段中使用 Anki 标准 TTS（如 `{{tts en_US:Front}}` 或 `[anki:tts lang=en_US speed=0.9]句子[/anki:tts]`），Mecard 导入后会自动转为离线朗读项；普通中文概念卡不要添加 TTS。
    - 若需要看图区域挖空且能准确获取区域坐标，可按 Anki 23.10+ 原生 Image Occlusion 字段格式生成（Mecard 原生支持转换为分组图片遮挡卡）；否则保持清晰标注原图配合问答即可。
11. 不伪造学习记录、评分历史或复习排期。

五、完成与交付

1. 在内部检查知识准确性、重复内容、答案泄露、公式单位、HTML 转义以及媒体文件存在性，修正发现的问题。
2. 校验实际生成的 `.apkg` 能正常解压打开，其 SQLite 数据库中的牌组、模型、笔记、卡片与 `media` 映射完全一致。
3. 直接提供可下载的 `.apkg` 文件，并简短说明牌组名称、子牌组结构、笔记与卡片数量、处理的资料范围，以及确实存在的遗漏或待核实内容。
4. 内容过多时按完整章节分包，不能截断知识点，也不能用“其余略”代替未完成内容。
5. 如果当前环境无法运行代码或生成附件，明确说明限制，并直接改用「Mecard 原生文本 / Markdown 制卡格式」输出卡片或提供完整可运行的打包脚本；不要声称已生成文件或给出虚假下载链接。

下面是需要整理的资料：
【在这里粘贴资料，或读取我附上的文件】''';
