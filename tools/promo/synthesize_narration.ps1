# Optional local system speech; does not contact an online voice service.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Speech
$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$audioRoot = Join-Path $repoRoot 'docs/promo/assets/audio/narration'
[IO.Directory]::CreateDirectory($audioRoot) | Out-Null
$speech = [System.Speech.Synthesis.SpeechSynthesizer]::new()
$speech.SelectVoice('Microsoft Huihui Desktop')
$speech.Rate = 1
$lines = @{
    'promo-45s' = @(
        '我以为自己很稳。直到，节奏警察来查拍。',
        '耳朵说，差不多。拍点说，你刚才抢跑了。',
        '偏早，准时，还是偏晚？每次击弦，都有时间证据。',
        '这是 Rhythm Cop。看波形，找偏差。它关注击弦时机，不判断音高。',
        '先别急着加速。设置适合自己的速度，跟拍练习，看准时反馈和连击。',
        '刚才哪里飘了？停下来回放，定位波形，把那一下听清楚。',
        '谱例、节奏型和练习计划，让下次练习有个起点。',
        '你更容易抢拍，还是拖拍？评论区见。'
    )
    'feature-demo-150s' = @(
        '练吉他的时候，你真的跟上拍子了吗？Rhythm Cop 是一款 Windows 吉他节奏训练工具。接下来用合成样例和当前界面，演示它的主要功能。',
        '先统一判定条件。这里使用每分钟一百拍，四四拍，四分音符。准时公差为正负二十毫秒。因为导入的是合成文件，补偿设为零。真实声卡演奏需要使用校准后的补偿。',
        '从波形页面导入音频，输入对应的节拍设置，再开始分析。这份样例刻意混入了偏早和偏晚的短音。先听几拍。',
        '击弦在目标拍点之前，是偏早；之后，是偏晚；在公差范围内，就是准时。放大波形，可以看见音头和目标拍点的位置。这是自由节拍模式，静音不会自动算成漏拍。',
        '保持相同参数，换一份击点整齐的合成样例。检测结果跟着输入变化。这两份音频用于说明判定逻辑，不代表任何人的练习前后效果。',
        '分析结束后，可以播放、暂停、回到开头，也可以直接点击波形定位。把问题听清楚，再决定下一次练什么。试听确认后，保存音频。',
        '练习条目可以添加结构化谱例，或者自己编排节奏。按谱练习时，会按目标位置判断漏弹和多弹。图片谱例只用来看谱；这里检测的是击弦时机，不判断音高。',
        '在项目或条目中设置练习计划，再进入练习。结束后查看练习时长、准时率和时间偏差，让下一次练习有据可依。画面中的练习记录是演示数据。',
        '准备真实演奏时，接上吉他和声卡，选择输入与同一声卡输出，检查电平并完成跟拍校准。开始练习后，一小节预备拍结束，才进入评分。',
        'Rhythm Cop，把我觉得挺准，变成我知道哪里不准。用你的真实演奏，完成最后一段展示。'
    )
}
try {
    foreach ($edition in $lines.Keys) {
        for ($i=0; $i -lt $lines[$edition].Count; $i++) {
            $path = Join-Path $audioRoot ('{0}-{1:00}.wav' -f $edition,$i)
            $speech.SetOutputToWaveFile($path)
            $speech.Speak($lines[$edition][$i])
            $speech.SetOutputToNull()
        }
    }
} finally { $speech.Dispose() }
$lines | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $audioRoot 'script.json') -Encoding utf8
'Narration generated with the local Microsoft Huihui Desktop system voice.' | Set-Content -LiteralPath (Join-Path $audioRoot 'VOICE.txt') -Encoding utf8
Write-Output "Created system narration in $audioRoot"
