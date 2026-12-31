# PixEz 收藏版 · Android ARM64

原项目 **[PixEz Flutter · Notsfsssf/pixez-flutter](https://github.com/Notsfsssf/pixez-flutter)**

这是我基于 PixEz Flutter 做的个人自用修改版，和原项目没有官方关联。因为收藏的作品越来越多，想让以前喜欢的作品更容易翻出来，就陆续加了收藏夹、随机浏览、搜索和推荐等功能。感兴趣的朋友欢迎下载试用！

感谢原作者和所有贡献者。如果遇到收藏版特有的问题，请在本仓库反馈。

[下载最新安装包](https://github.com/badiano/PixEz-Collections-Android/releases/latest) · [所有版本](https://github.com/badiano/PixEz-Collections-Android/releases)

首次安装或从 v12 升级时，在 Assets 下载 `PixEz-Collections-v*-arm64.apk` 并确认安装。已安装收藏版的用户请保留旧版，直接覆盖更新。无需 GitHub 账号。

从 v13 起，应用启动和回到前台时会自动检查公开发行版，成功检查后 6 小时内不重复提醒。也可以在「更多 → 收藏版更新」随时检查，包括曾跳过的版本。点「下载更新」后可查看进度或取消。首次更新时请按系统提示允许此来源安装应用，并在安装界面确认。更新检查不会上传收藏内容、浏览记录或 Pixiv 凭据。

## v36 开发版 · 标签匹配与纠错

- 在收藏作品搜索中输入标签后，点筛选旁的「标签匹配说明」。智能收藏夹编辑器里点「匹配说明与精确标签」。可查看关联写法、词典来源，以及本机索引中有多个候选的首字母缩写或译名。预览作品时，标题下方会显示实际命中的标签或译名。
- 例如，普通查询 `GBC` 会关联 `Girls Band Cry` 和 `ガールズバンドクライ`。勾选精确标签后变成 `=GBC`，只匹配完整的 GBC 标签或译名，忽略大小写。取消勾选即可恢复关联。普通收藏搜索仍可搜索标题，精确标签不匹配标题。
- `[=GBC OR 星空] AND [雨] -漫画` 表示第一组满足任一条件，还要有雨，并排除漫画。也可用 `+=GBC` 要求该写法，或用 `-=GBC` 只排除该写法。切换只作用于当前条件，不改账号词典。保存精确规则后请用 v36 或更新版本恢复该规则。
- 在线作品标签搜索也可输入 `=GBC`。客户端会在 Pixiv 实际返回的候选中核对完整标签和译名，无法补回服务端未返回的作品。

## v35 开发版 · 备份与恢复

- 换机前在「收藏整理 → 更多 → 导出备份」选择「包含封面」，把 JSON 保存到应用外。相册封面只保存 256 × 256 的方形缩略图，作品封面保存作品 ID。选择「不含相册封面」仍会保留作品封面。
- 在新设备登录同一 Pixiv 账号，通过「更多 → 导入备份」选择文件。预览会列出新增收藏夹、作品归类、封面、词典和索引变化。确认前不会写入。也可以从「自动备份」选择本机快照。
- 同一 ID 的收藏夹沿用本机名称、规则和排序，普通夹补入缺少的作品。自动封面可补入备份里的自定义封面。两边都有不同的自定义封面时，默认保留本机，勾选后才替换。可从「收藏夹历史」撤销收藏夹和封面更改，索引与词典不随之回退。
- 新版 JSON 带 SHA-256 校验值，仍是明文，可能包含私密收藏 ID 和相册缩略图，请妥善保管。v35 可读旧备份，但旧文件没有相册封面和校验值。新版文件需用 v35 或支持该格式的版本导入。

## v34 收藏夹封面、批量整理与重复检查

- 在收藏夹列表右侧菜单点「管理封面」，或进入夹内的「夹内排序与封面 → 设置封面」。可按标题、标签或 ID 找夹内作品，或从手机相册选择并预览方形封面。恢复自动封面后使用默认顺序的第一件作品。
- v34 的相册图片仅在本机保存 256 × 256 的居中方形缩略图，不随 JSON 或自动备份导出。更换后，旧图可能仍由最近 10 次收藏夹历史引用。夹内作品封面仍按作品 ID 备份。
- 进入「多选 → 批量选择」可全选本页、反选本页、按当前显示顺序跨页选范围、全选当前列表或清空选择。随后可加入多个普通夹，或从普通夹移动、移除。
- 「收藏整理 → 更多 → 检查重复作品」按作品 ID 查找同时归入多个普通收藏夹的作品。可按作品 ID 或夹名搜索，勾选保留位置，或批量指定保留夹。批量操作只影响当前结果中本来就在指定夹的作品。点「待处理」核对，确认后才写入。至少保留一个普通夹，不修改智能夹规则，不取消 Pixiv 收藏。可在「更多 → 收藏夹历史」恢复整批操作。

## v33 高级筛选

在线搜索结果点「高级筛选」。收藏整理打开搜索，选「作品」或进入某位作者的收藏作品，点结果数量旁的调节按钮。收藏中无需关键词也可筛选，支持限定当前收藏夹、打乱结果和一键清除。常用筛选按账号保存，在线和本机分开。

收藏量和作品页数可分别设上下限，留空或填 0 表示不限。发布时间按本地日期，包含开始和结束当天。快捷时间范围在套用时按当天重算。排除标签用逗号分隔，例如 `GBC，夜景`。命中任意一项、已识别的同义标签或译名就排除，标题含该词不会单独触发排除。

在线筛选作用于每批已获取的作品，若本批为空可继续查找。收藏筛选使用已索引的公开和私密作品，收藏量为索引时的数值，发布时间与收藏时间不同。

## v32 首页浏览兴趣分级

「为你推荐」在下次刷新时使用本机详情页的前台停留档位。新打开的作品不足 3 秒只记历史和去重，满 3 秒轻度加权，满 12 秒提高到轻度的 3 倍基础权重，再按时间和顺序衰减。收藏仍决定长期偏好，已纳入收藏的同一件作品不再重复计入浏览兴趣。隐藏的作品和已选择减少推荐的作者不贡献近期浏览加分。

仅当前选中的 Android 详情页计时。预加载、切到后台或详情页被其他路由盖住时不计时。短暂重开不会覆盖已有的深度浏览时间。旧记录按轻度处理。档位随本机浏览记录保存，不上传。可在「为你推荐 → 偏好」关闭「根据近期浏览调整排序」，保留去重。

## v31 推荐反馈与作者搜索

长按「为你推荐」中的作品，隐藏作品或调整作者推荐后可立即撤销。在「偏好 → 推荐反馈」按名称或 ID 查找、勾选要恢复的作品或作者，点「选好」再「应用并刷新」。旧记录只显示 ID。新记录的作品标题、作者名仅保存在本机对应账号下。恢复只解除所选限制，其他筛选仍有效。

收藏整理的作者搜索优先显示精确匹配，其次是前缀匹配。直接输入优先匹配昵称，输入 `@账号` 优先匹配账号。

## v30 更新检查与首页翻页

自动和手动检查优先读取 GitHub 最新正式版附件 `collections.json`，无需消耗 REST API 匿名额度。清单缺失或无效时改查原 API。两条通道都校验版本、安装包地址、大小和 SHA-256。v29 及更早版本如果遇到限流，请从发布页下载 v30 覆盖安装。

首页每页最多保留 24 件未展示的新候选，仅在下一页参与一次重新排序。翻页时重新检查屏蔽和去重条件，刷新即清空，不新增网络请求。

## v29 首页个性化推荐

在「为你推荐 → 偏好」选择偏好优先、均衡或多探索，对应每 12、6、3 个位置安排一次探索。探索时参考曝光量、收藏比例和题材差异，减少极少样本带来的误判。翻页时接续上页的探索节奏，优先错开相邻作者并减少近三件作品的题材重复。

最近 200 条浏览按实际时间和顺序加权，时间权重每 7 天减半，满 60 天停止兴趣加权。开关只控制兴趣加权，去重仍然有效。收藏按收藏顺序估算长期偏好。所有调整在本机对已有候选排序，不增加网络请求。

## v28 收藏整理界面

索引数量放在标题下方。下拉或点「更多 → 同步最新」更新收藏，尚未完成索引时可直接补齐。收藏夹里的排序、手动拖动和封面设置集中到排序图标。多选时仅显示选中作品相关的操作。收藏夹列表右侧菜单可重命名、编辑规则或删除。

底部分页显示浏览进度，点中间的数字跳转。窄屏下打乱和范围打乱以图标显示。

## v27 相似筛选与快照导出

在「找相似」结果顶部点选共同标签，可要求同时匹配多个标签，或开启「至少 2 个」。数量表示各标签在全部相似结果中的作品数。筛选沿用已加载的结果，支持打乱和恢复相似度排序。

在「更多 → 自动备份」点任一快照右侧下载图标即可单独导出该版本，不用先合并。导出文件为明文 JSON，请妥善保存。取消文件选择不再报错，目标文件无法打开时会提示失败。

## v26 收藏发现与自动备份

在「新建智能收藏夹」点「根据收藏推荐规则」，可预览按标签归并的候选。进入收藏整理 → 多选，选一件后点「找相似」，按共同标签的稀有程度在已索引的公开和私密收藏中查找，支持打乱。全程本地匹配。

Android 在同步、索引结束及收藏夹或词典变更后自动保存。更多 → 自动备份可预览并合并最近 7 份不同的本机快照。文件为应用私有目录内的明文 JSON，包含收藏夹、规则、标签词典、作品 ID 和索引进度，从 v35 起还包含相册封面缩略图，不含作品原图、常用搜索或浏览历史。卸载或清除数据会删除快照，请定期导出到其他位置。合并保留现有相同 ID 的规则与非空索引。

## v25 常用条件与推荐去重

在「组合标签」或「分组选择」点「保存条件」，之后点「常用条件」即可复用。组合面板点选后直接应用，分组面板点选后可以继续编辑。只保存标签表达式，不保存所在收藏夹和排序。按账号保存在本机，收藏与在线搜索分开，清除搜索历史不会删除常用条件。

本地标签联想优先完整匹配、前缀匹配，再按当前范围内的作品数排序。同一作品只计一次。个性化首页在每批候选里先展示新作品，数量不足时再用旧作品补齐，严格去重设置仍然有效。

## v24 标签匹配预览

编辑智能收藏夹或在收藏作品搜索里分组选择时，可查看已索引的匹配数量，点「预览作品」浏览列表。夹内搜索的联想和预览都限定在当前范围。

## v23 分组搜索

收藏作品、普通作品、小说的标签搜索和首页兴趣共用分组规则。点组合标签图标 → 分组选择，输入关键词后依次点选，点加号新建一组。例子 `[GBC OR 孤独摇滚] AND [吉他 OR 夜景]` 要求每组至少命中一个标签。收藏搜索和智能收藏夹仅用本地联想，普通搜索可补充在线联想。

## v22 智能收藏夹分组

点「分组选择」，输入关键词后可连续选中多个标签。每组内任一标签命中即可，组间默认任一组，也可切换为每组都要命中。

## v21 整理收藏夹

「未分类」展示未加入普通收藏夹的已索引作品。支持设置封面、夹内排序，普通收藏夹还可手动拖动调整顺序。

## v20 搜索深度、个性化排序与标签词典

在在线作品搜索的排序栏中点「每批最多 3 页」，可选 1、3、6、10 页。页数越多，请求次数和等待时间也越多。每批获取的结果先去重再排序，遇到超时会保留已取得的作品。原排序和最新发布沿用单页加载。

「个性化排序」优先匹配关键词和标签，再结合本机已索引的收藏、近期浏览和推荐偏好调整同等匹配的作品。偏好仅影响顺序，首页关闭近期浏览加权后，此模式也不使用近期浏览加权。

在「更多 → 标签词典」新建别名组，每行一个标签或用逗号分隔，首行为主标签。例如「星空乐队,StarryBand,星空バンド」。每组 2 至 10 个写法，使用不带空格的单个标签。点击已有分组可修改。词典按账号保存在本机，重新搜索或刷新推荐时生效。在线查询会向 Pixiv 发送相关写法。导出的收藏备份包含自定义词典，导入时跳过与本机重叠的分组。收藏夹历史不会回退词典。

## v19 上下滑动速度与兴趣画像

在「更多 → 上下滑动速度」调整 0.5× 至 3.0×，可先在面板内试滑再保存。默认 1.0×。常用作品列表、收藏整理、作者作品、作品详情和缩略图支持纵向拖动调速。滑动惯性、横向翻页、边缘下拉刷新和进度条定位保持原逻辑。设置保存在本机。

在「为你推荐 → 偏好 → 兴趣画像」展开收藏偏好、近期浏览，查看按本机数据估算的热门标签，每组最多 10 个。同义标签归并，可直接设置多推荐或不推荐。收藏偏好包含已索引的私密收藏。关闭近期浏览加权后，仍保留浏览记录和去重设置。相近分数的作品会优先错开重复题材。

## v18 收藏夹历史

收藏整理右上角「更多 → 收藏夹历史」按账号保存最近 10 次操作前的状态。新建、重命名、调整顺序、编辑规则、加入、移动、移除、删除、合并备份及恢复前都自动保存。点击某次记录并确认后，全部收藏夹回到该时间点。恢复前的状态也会保存，可再次恢复。普通夹恢复手动归类，智能夹按恢复的规则和最新索引重新计算。收藏索引和 Pixiv 账号数据不回退。

在收藏夹列表中点击垃圾桶并确认，可删除本机收藏夹。导入备份前会显示普通夹、智能夹、公开及私密索引数量。导出使用 JSON 文件，包含当前收藏夹、作品 ID、规则、自定义词典及索引进度，未加密，请妥善保管。历史只存在当前设备，清除应用数据或卸载前请先导出。

## v17 收藏夹整理

在「收藏整理 → 收藏夹」按名称查找，普通夹显示作品数，点铅笔可重命名。智能夹按规则更新，点调节图标编辑。

长按收藏整理里的作品，或多选后点「加入收藏夹」。可以搜索并勾选多个普通夹，切换搜索词后仍保留勾选。点右上角新建按钮会立即创建并选中新夹，最后点底部按钮加入。已在目标夹的作品不会重复添加。

在普通夹内勾选「从当前夹移出」可改为移动。只变更本机归类，不会取消 Pixiv 收藏，其他夹中的同一作品保留。更换设备前可从右上角导出本地备份。

## v16 推荐偏好

首页「为你推荐」切到个性化，点「偏好」选择偏好优先、均衡或多探索。每 12、6 或 3 个位置留一个按原候选顺序探索，同时减少相同作者连排。默认均衡。

打开「优先看新面孔」后，过滤最近 7 天进入推荐列表的作品（最多 2000 条）及可用的近期浏览记录（最多 200 条）。如果没有符合条件的作品，可继续加载下一批或调整偏好。

长按作品选「调整作品标签」，逐个设置多推荐、默认或不推荐。同义标签一起生效。在首页偏好里可恢复默认。设置按账号保存在本机，仅影响个性化推荐。

## 搜索与组合标签

v15 将智能收藏夹的标签别名用于作品、小说的标签搜索、收藏作品搜索和首页推荐标签。例如 GBC、Girls Band Cry 和对应的日文标签可以匹配同一主题。在线搜索会向 Pixiv 发送查询标签及关联写法，收藏搜索在本机完成。

点组合标签按钮，可分别填写任选、必含和排除条件。例如输入「gbc OR 孤独摇滚 +吉他 -漫画」，表示任选一个作品主题，同时要求吉他，排除漫画。

在线作品搜索可以切换智能排序、精确标签、近期热门、冷门佳作、随机浏览等模式。扩展排序默认每批最多合并三页结果，跨页去重后再排序。可以按作品类型、方向、页数和收藏数筛选，隐藏看过或已收藏的作品，并保存一组常用条件。

## 智能收藏夹

进入「收藏整理 → 收藏夹 → 新建智能收藏夹」。多个标签用空格分隔，选择 AND 或 OR，可用减号排除标签。点击智能夹旁的调节图标修改条件。例如 gbc 夜景 选择 AND 将收录同时符合 GBC 和夜景的作品。标题不参与匹配。

按账号合并已索引的公开和私密收藏，同步后更新。首次升级会在本机分批整理已有标签。规则随本地备份导出。内置别名、Pixiv 标签译名和英文首字母推断都有覆盖范围，遗漏时可添加全称并选择 OR。

## 个性化推荐

结合本机已有收藏索引、近期浏览及近期和历史公开收藏的相关作品。长按个性化推荐卡片可以保存、查看推荐依据、调整偏好、隐藏作品或重置反馈。近 7 天进入推荐列表的作品会降权，最多保留 2000 项记录。可切回 Pixiv 原推荐。

## 标签偏好

首页「为你推荐 → 设置推荐标签」支持输入联想。多个标签用空格分开，选择「全部匹配 AND」或「任一匹配 OR」，然后「应用并刷新」。例如 `gbc 夜景` 可提高相关作品的排序，其他题材仍会出现。清空偏好后恢复原来的个性化推荐。

作品、小说的标签搜索和收藏作品搜索也支持这两种模式。收藏搜索使用本机索引，在线搜索和首页标签补充会请求 Pixiv。常见别名表在 `lib/page/search/tag_query.dart`。

## 构建与发布

本版本基于 [Notsfsssf/pixez-flutter](https://github.com/Notsfsssf/pixez-flutter/tree/f11be4ddf03775175006e4b3ebd70c446961f4e6)，遵循原项目许可证。下方为上游说明，下载收藏版请使用本页顶部链接。

1. 使用 `mise.toml` 指定的 Flutter 3.50.4（Dart 3.14.4），准备 Android SDK 37、NDK 28.2.13676358、Android CMake 3.22.1。按 `plugins/rhttp/rhttp/rust/rust-toolchain.toml` 安装 Rust（`rustup toolchain install 1.98.1 --profile minimal --target aarch64-linux-android`）。Windows 下运行完整测试还需要 Visual Studio 的 C++ 生成工具和 Windows SDK。仅构建 Android ARM64 时可在 PowerShell 设置 `$env:RUSTUP_TOOLCHAIN = "1.98.1"`，避免自动安装其他平台的 Rust 目标。收藏版需要在本机 Gradle 用户配置里设置 `pixezLibraryBuild=true`，也可仅在当前会话执行 `$env:GRADLE_OPTS += " -Dorg.gradle.project.pixezLibraryBuild=true"`。
2. 锁文件使用 `https://pub.flutter-io.cn`，请确认 `PUB_HOSTED_URL` 与之匹配。如果 Windows 未开启开发者模式且只构建 Android，可先在当前 PowerShell 会话中执行 `$env:FLUTTER_WINDOWS = $env:FLUTTER_LINUX = "false"`，避免创建桌面插件符号链接。在根目录执行 `flutter pub get --no-example --enforce-lockfile`。进入 `plugins/rhttp/rhttp` 执行 `flutter pub get --no-example` 和 `dart run build_runner build`，再回到根目录运行 `dart run build_runner build`。
3. 运行 `flutter test --no-pub`，再执行 `flutter build apk --release --no-pub --target-platform android-arm64 --split-per-abi --dart-define=COLLECTIONS_VERSION=36`。收藏版沿用首次安装时的签名。换机后，Gradle 自动生成的调试密钥无法覆盖旧版。请在仓库外保管原签名材料，对 APK 副本重新签名，用 `apksigner verify --print-certs` 对照已发布版本核验证书，并确认包名为 `com.perol.pixez.library.debug`。不要卸载旧版来解决签名冲突。
4. 后续发布同步递增 Gradle 中的收藏版版本号、版本名和上述版本参数。核对应用 ID、版本号和签名证书后再上传到 GitHub Releases。使用 `v13` 这样的整数标签，先执行 `dart tool/create_collection_manifest.dart 36 PixEz-Collections-v36-arm64.apk notes.md`（第三个参数为发布说明文件），同时上传 APK 和生成的 `collections.json` 并设为最新正式版。发布后用 `dart tool/verify_collection_release.dart 36` 从公开地址下载，验证版本与 SHA-256。请勿上传密钥或包含本机登录信息的文件。

---

<img src="./android/app/src/main/res/mipmap-xxhdpi/ic_launcher_round.png" alt="logo" width="144" height="144" align="right" />

# PixEz Flutter ![](https://camo.githubusercontent.com/f2b4fa6779c8a4825e0e7347076746a2047ed100/68747470733a2f2f696d672e736869656c64732e696f2f62616467652f6c6963656e73652d47504c2d2d332e302d6f72616e67652e737667)

[English README Here](./.github/README_en.md)<br />
[README Bahasa Indonesia klik disini](./.github/README_id.md)

使用 Flutter 编写的 pixiv 第三方客户端。

同样支持中国大陆地区直连。

🎵 Mili - In Hell We Live, Lament 🎵 

# 下载

推荐渠道顺序为从左到右。

|系统|应用市场|GitHub|云盘|
|:---:|:---:|:---:|:---:|
|Android|[Google Play](https://play.google.com/store/apps/details?id=com.perol.play.pixez)|[Release](https://github.com/Notsfsssf/pixez-flutter/releases/latest)|[蓝奏云](https://wwa.lanzoui.com/b0ded45id)<br />**临时，不推荐**|
|iOS|[App Store(美区)](https://apps.apple.com/us/app/pixez/id1494435126)|[Action Ipa](https://github.com/Notsfsssf/pixez-flutter/actions/workflows/build_ios.yml)|/|
|Windows|/|[Nightly MSIX](https://github.com/Notsfsssf/pixez-flutter/actions/workflows/build_windows.yml)|/|

# 预览

|![Preview](./.github/preview/2.jpg) | ![Preview](./.github/preview/1.jpg) | 
|:-------------------:|:------------------------:|

# 关于项目 / About Repository

如你所见，Flutter 是一个能够帮助开发者快速开发界面的框架。

拥有的 Hot Reload 热重载，可以极大缩减 debug 成本，所见即所得，快速交流；

利用 PlatformChannel，可以为不同平台编写不同的平台特性的独有功能；

应用使用了 `mobx`，`flutter_bloc` (逐步弃用)，`provider` 进行状态管理，`custompainter` 来播放 ugoira。

## 贡献 / Contribute

本项目目前的贡献者列表如下：

<table>
  <tr>
    <td align="center"><a href="https://github.com/Notsfsssf"><img src="https://avatars3.githubusercontent.com/u/16934707?v=4" width="100px;" alt=""/><br /><sub><b>Perol_Notsfsssf</b></sub></a><br /><a href="https://github.com/Skimige/pixez-flutter/commits?author=Notsfsssf" title="Code">💻</a></td>
    <td align="center"><a href="https://xyx.moe"><img src="https://avatars3.githubusercontent.com/u/9017470?v=4" width="100px;" alt=""/><br /><sub><b>Skimige</b></sub></a><br /><a href="https://github.com/Skimige/pixez-flutter/commits?author=Skimige" title="Documentation">📖</a></td>
    <td align="center"><a href="https://github.com/TragicLifeHu"><img src="https://avatars3.githubusercontent.com/u/16817202?v=4" width="100px;" alt=""/><br /><sub><b>Tragic Life</b></sub></a><br /><a href="#translation-TragicLifeHu" title="Translation">🌍 (zh_TW)</a></td>
    <td align="center"><a href="http://ivtune.net"><img src="https://avatars0.githubusercontent.com/u/54385201?v=4" width="100px;" alt=""/><br /><sub><b>karin722</b></sub></a><br /><a href="#translation-karin722" title="Translation">🌍 (ja)</a></td>
    <td align="center"><a href="http://archman.fun"><img src="https://avatars0.githubusercontent.com/u/68731023?v=4" width="100px;" alt=""/><br /><sub><b>Romani-Archman</b></sub></a><br /><a href="https://github.com/Skimige/pixez-flutter/commits?author=Romani-Archman" title="Documentation">📖</a></td>
    <td align="center"><a href="https://github.com/itzXian"><img src="https://avatars1.githubusercontent.com/u/34748039?v=4" width="100px;" alt=""/><br /><sub><b>Xian</b></sub></a><br /><a href="#translation-itzXian" title="Translation">🌍 (en_US)</a></td>
    <td align="center"><a href="https://github.com/ReikiAigawara"><img src="https://avatars1.githubusercontent.com/u/66962815?v=4" width="100px;" alt=""/><br /><sub><b>Reiki Aigawara</b></sub></a><br /><a href="#translation-ReikiAigawara" title="Translation">🌍 (id_ID)</a></td>
  </tr>
</table>

如果你是有能人士，愿意为本项目贡献代码，请不要犹豫提交 Pull Request 吧！

本应用也使用了 `intl` 进行国际化，欢迎贡献[翻译](lib/l10n/intl_en_US.arb)！

觉得有些地方设计的不妥？同样欢迎分享设计。

## 常见问题及交流反馈

[使用指南 & 常见问题在这里](.github/FAQ.md)，反馈问题 / 加群询问之前请先看！（特别是旧原生版用户）

邮件反馈：PxezFeedback@outlook.com

也可以在 Telegram 群交流反馈：[@PixEzViewer](https://t.me/PixEzChannel)

Discord: [@PixEz](https://discord.gg/Em9AeJbg)

也可以进企鹅群交流经验或者反馈：815791942（闲聊为主）
