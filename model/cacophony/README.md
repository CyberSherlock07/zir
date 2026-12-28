# Модель виду тварини (експеримент)

`saved_model.keras` і `saved_model.json` — модель The Cacophony Project, випуск
[AI-Model server-v1.4](https://github.com/TheCacophonyProject/AI-Model/releases/tag/server-v1.4), без змін.
Ліцензія — GPL-3.0 (текст у файлі `LICENSE`). Код підготовки кадрів у `Species.swift` написано за оригінальним
[classifier-pipeline](https://github.com/TheCacophonyProject/classifier-pipeline) (теж GPL-3.0), тож застосунок
із цією моделлю поширюється на умовах GPL-3.0.

Мережа EfficientNetV2-B3, вхід 320×320×3 (мозаїка 5×5 вирізок одного об'єкта), вихід — 18 імовірностей:
bird, cat, chicken, deer, dog, false-positive, hedgehog, human, kiwi, leporidae, mustelid, penguin, possum,
rodent, sheep, vehicle, macropod, weka.

Під час збирання `convert_cacophony.py` перетворює модель на Core ML (`Cacophony.mlpackage`). Якщо перетворення
не вдається, застосунок збирається без неї, а перемикач «Вид тварини» стає недоступним.

## Обмеження

Модель навчена на температурі пікселів від нерухомих камер 160×120 у Новій Зеландії та Австралії. Приціл дає
8-бітне відео без температури, тому замість неї береться яскравість, а замість різниці з тлом — різниця з
медіаною кадру. На 240 розмічених теплових знімках (нерухомих) модель назвала людиною 80% тварин. На відео з
тваринами через приціл вона не перевірялася. Підпис виду в застосунку — здогад, а не результат.
