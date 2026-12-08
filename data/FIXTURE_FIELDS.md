# Optional fixture colour fields (fixtures/*.json)

- `hsi`: `true` if an official manufacturer page, manual or catalogue states an HSI mode for the model; otherwise `null` (not stated or not checked). Never inferred from `rgb` or the model name.
- `gm_tint`: same rule, for a user-adjustable green-magenta (G/M) control. Colour-accuracy tolerances such as "+/- 1/8 green-magenta" do not count.
- `color_source`: present only when one of the above is `true`. Per field: `url`, `accessed`, and `page` (PDF page) for catalogue entries.

`null` does not mean unsupported. `rgb` is the older field and is unchanged. Most values were matched by keyword in the model's official document; series documents shared with non-RGB models were skipped.
