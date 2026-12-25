namespace Tracker.Codec

set_option maxRecDepth 200000

/-- Representation of an effect command with an effect byte and an operand byte. -/
structure EffectCmd where
  effect : UInt8
  operand : UInt8
deriving Repr, DecidableEq, Inhabited

def EMPTY_EFFECT : UInt8 := 0x00
def EMPTY_OPERAND : UInt8 := 0x00

-- FastTracker II XM Effect values
def XM_EFFECT_ARPEGGIO : UInt8 := 0x00
def XM_EFFECT_PORTA_UP : UInt8 := 0x01
def XM_EFFECT_PORTA_DOWN : UInt8 := 0x02
def XM_EFFECT_TONE_PORTA : UInt8 := 0x03
def XM_EFFECT_VIBRATO : UInt8 := 0x04
def XM_EFFECT_TONE_PORTA_VOL_SLIDE : UInt8 := 0x05
def XM_EFFECT_VIBRATO_VOL_SLIDE : UInt8 := 0x06
def XM_EFFECT_TREMOLO : UInt8 := 0x07
def XM_EFFECT_SET_PANNING : UInt8 := 0x08
def XM_EFFECT_SAMPLE_OFFSET : UInt8 := 0x09
def XM_EFFECT_VOLUME_SLIDE : UInt8 := 0x0A
def XM_EFFECT_POSITION_JUMP : UInt8 := 0x0B
def XM_EFFECT_VOLUME : UInt8 := 0x0C
def XM_EFFECT_PATTERN_BREAK : UInt8 := 0x0D
def XM_EFFECT_EXTENDED : UInt8 := 0x0E
def XM_EFFECT_SET_TEMPO : UInt8 := 0x0F
def XM_EFFECT_GLOBAL_VOLUME : UInt8 := 0x10
def XM_EFFECT_GLOBAL_VOLUME_SLIDE : UInt8 := 0x11
def XM_EFFECT_KEY_OFF : UInt8 := 0x14
def XM_EFFECT_SET_ENVELOPE_POS : UInt8 := 0x15
def XM_EFFECT_PANNING_SLIDE : UInt8 := 0x19
def XM_EFFECT_MULTI_RETRIG : UInt8 := 0x1B
def XM_EFFECT_TREMOR : UInt8 := 0x1D
def XM_EFFECT_EXTRA_FINE_PORTA : UInt8 := 0x21

-- Core internal extended effect definitions
def INTERNAL_EFFECT_NONZERO_ARPEGGIO : UInt8 := 0x20
def INTERNAL_EFFECT_EXTENDED_BASE : UInt8 := 0x30
def INTERNAL_EFFECT_EXTENDED_MAX : UInt8 := 0x3F
def INTERNAL_EFFECT_EXTRA_FINE_PORTA_BASE : UInt8 := 0x40
def INTERNAL_EFFECT_EXTRA_FINE_PORTA_MIN : UInt8 := 0x41
def INTERNAL_EFFECT_EXTRA_FINE_PORTA_MAX : UInt8 := 0x42
def INTERNAL_EFFECT_TONE_PORTAMENTO : UInt8 := 0x03
def INTERNAL_EFFECT_VIBRATO_COMPAT : UInt8 := 0x04
def INTERNAL_EFFECT_PANNING : UInt8 := 0x08
def INTERNAL_EFFECT_VOLUME_SLIDE : UInt8 := 0x0A
def INTERNAL_EFFECT_PANNING_SLIDE : UInt8 := 0x19
def INTERNAL_EFFECT_FINE_VOLUME_SLIDE_UP : UInt8 := 0x3A
def INTERNAL_EFFECT_FINE_VOLUME_SLIDE_DOWN : UInt8 := 0x3B

-- Volume Column commands (high nibble)
def XM_VOLUME_EMPTY : UInt8 := 0x00
def XM_VOLUME_SET_MIN : UInt8 := 0x10
def XM_VOLUME_SET_MAX : UInt8 := 0x50
def XM_VOLUME_COMMAND_MIN : UInt8 := 0x60
def XM_VOLUME_SLIDE_DOWN : UInt8 := 0x06
def XM_VOLUME_SLIDE_UP : UInt8 := 0x07
def XM_VOLUME_FINE_DOWN : UInt8 := 0x08
def XM_VOLUME_FINE_UP : UInt8 := 0x09
def XM_VOLUME_SET_VIBRATO_SPEED : UInt8 := 0x0A
def XM_VOLUME_VIBRATO : UInt8 := 0x0B
def XM_VOLUME_SET_PANNING : UInt8 := 0x0C
def XM_VOLUME_PANNING_SLIDE_LEFT : UInt8 := 0x0D
def XM_VOLUME_PANNING_SLIDE_RIGHT : UInt8 := 0x0E
def XM_VOLUME_TONE_PORTAMENTO : UInt8 := 0x0F

/-- 64-step volume to 255-step core volume translation. -/
def vol64To255 (vol : UInt8) : UInt8 :=
  let v := if vol.toNat > 64 then 64 else vol.toNat
  UInt8.ofNat (((v * 261120 + 65535) >>> 16) &&& 0xFF)

/-- 255-step core volume to 64-step XM volume translation. -/
def vol255To64 (vol : UInt8) : UInt8 :=
  UInt8.ofNat ((vol.toNat * 64) / 255)

/-- 16-step panning to 255-step core panning translation. -/
def pan15To255 (p : UInt8) : UInt8 :=
  if p.toNat >= 15 then 255 else UInt8.ofNat (p.toNat <<< 4)

/-- 255-step core panning to 16-step XM panning translation. -/
def pan255To15 (p : UInt8) : UInt8 :=
  UInt8.ofNat (p.toNat >>> 4)

/-- Validates whether an effect byte is part of the standard FastTracker II effect table. -/
def xmValidEffect (e : UInt8) : Bool :=
  e == 0 || e == 1 || e == 2 || e == 3 || e == 4 || e == 5 || e == 6 ||
  e == 7 || e == 8 || e == 9 || e == 10 || e == 11 || e == 12 || e == 13 ||
  e == 14 || e == 15 || e == 16 || e == 17 || e == 20 || e == 21 || e == 25 ||
  e == 27 || e == 29 || e == 33

/-- Converts an internal Core effect command to its XM file representation. -/
def coreEffectToXm (cmd : EffectCmd) : EffectCmd :=
  if cmd.effect == INTERNAL_EFFECT_NONZERO_ARPEGGIO then
    ⟨XM_EFFECT_ARPEGGIO, cmd.operand⟩
  else if cmd.effect >= INTERNAL_EFFECT_EXTENDED_BASE && cmd.effect <= INTERNAL_EFFECT_EXTENDED_MAX then
    let sub := cmd.effect.toNat - INTERNAL_EFFECT_EXTENDED_BASE.toNat
    let low := cmd.operand.toNat &&& 0x0F
    ⟨XM_EFFECT_EXTENDED, UInt8.ofNat ((sub <<< 4) ||| low)⟩
  else if cmd.effect >= INTERNAL_EFFECT_EXTRA_FINE_PORTA_MIN && cmd.effect <= INTERNAL_EFFECT_EXTRA_FINE_PORTA_MAX then
    let sub := cmd.effect.toNat - INTERNAL_EFFECT_EXTRA_FINE_PORTA_BASE.toNat
    let low := Nat.min cmd.operand.toNat 0x0F
    ⟨XM_EFFECT_EXTRA_FINE_PORTA, UInt8.ofNat ((sub <<< 4) ||| low)⟩
  else if cmd.effect == XM_EFFECT_VOLUME || cmd.effect == XM_EFFECT_GLOBAL_VOLUME then
    ⟨cmd.effect, vol255To64 cmd.operand⟩
  else
    cmd

/-- Parses an XM file effect command into its internal Core representation. -/
def xmEffectToCore (cmd : EffectCmd) : EffectCmd :=
  if !xmValidEffect cmd.effect then
    ⟨EMPTY_EFFECT, EMPTY_OPERAND⟩
  else if cmd.effect == XM_EFFECT_VOLUME || cmd.effect == XM_EFFECT_GLOBAL_VOLUME then
    ⟨cmd.effect, vol64To255 cmd.operand⟩
  else if cmd.effect == EMPTY_EFFECT && cmd.operand != EMPTY_OPERAND then
    ⟨INTERNAL_EFFECT_NONZERO_ARPEGGIO, cmd.operand⟩
  else if cmd.effect == XM_EFFECT_EXTENDED then
    let sub := cmd.operand.toNat >>> 4
    let low := cmd.operand.toNat &&& 0x0F
    ⟨UInt8.ofNat (sub + INTERNAL_EFFECT_EXTENDED_BASE.toNat), UInt8.ofNat low⟩
  else if cmd.effect == XM_EFFECT_EXTRA_FINE_PORTA then
    let sub := cmd.operand.toNat >>> 4
    let low := cmd.operand.toNat &&& 0x0F
    ⟨UInt8.ofNat (sub + INTERNAL_EFFECT_EXTRA_FINE_PORTA_BASE.toNat), UInt8.ofNat low⟩
  else
    cmd

/-- Decodes an XM volume-column byte into an equivalent Core EffectCommand. -/
def volumeColumnToCore (vol : UInt8) : EffectCmd :=
  if vol >= XM_VOLUME_SET_MIN && vol <= XM_VOLUME_SET_MAX then
    ⟨XM_EFFECT_VOLUME, vol64To255 (UInt8.ofNat (vol.toNat - XM_VOLUME_SET_MIN.toNat))⟩
  else if vol >= XM_VOLUME_COMMAND_MIN then
    let cmd := vol.toNat >>> 4
    let op := vol.toNat &&& 0x0F
    if op != 0 then
      if cmd == XM_VOLUME_SLIDE_DOWN.toNat then
        ⟨INTERNAL_EFFECT_VOLUME_SLIDE, UInt8.ofNat op⟩
      else if cmd == XM_VOLUME_SLIDE_UP.toNat then
        ⟨INTERNAL_EFFECT_VOLUME_SLIDE, UInt8.ofNat (op <<< 4)⟩
      else if cmd == XM_VOLUME_FINE_DOWN.toNat then
        ⟨INTERNAL_EFFECT_FINE_VOLUME_SLIDE_DOWN, UInt8.ofNat op⟩
      else if cmd == XM_VOLUME_FINE_UP.toNat then
        ⟨INTERNAL_EFFECT_FINE_VOLUME_SLIDE_UP, UInt8.ofNat op⟩
      else if cmd == XM_VOLUME_SET_VIBRATO_SPEED.toNat then
        ⟨INTERNAL_EFFECT_VIBRATO_COMPAT, UInt8.ofNat (op <<< 4)⟩
      else if cmd == XM_VOLUME_VIBRATO.toNat then
        ⟨INTERNAL_EFFECT_VIBRATO_COMPAT, UInt8.ofNat op⟩
      else if cmd == XM_VOLUME_SET_PANNING.toNat then
        ⟨INTERNAL_EFFECT_PANNING, pan15To255 (UInt8.ofNat op)⟩
      else if cmd == XM_VOLUME_PANNING_SLIDE_LEFT.toNat then
        ⟨INTERNAL_EFFECT_PANNING_SLIDE, UInt8.ofNat op⟩
      else if cmd == XM_VOLUME_PANNING_SLIDE_RIGHT.toNat then
        ⟨INTERNAL_EFFECT_PANNING_SLIDE, UInt8.ofNat (op <<< 4)⟩
      else if cmd == XM_VOLUME_TONE_PORTAMENTO.toNat then
        ⟨INTERNAL_EFFECT_TONE_PORTAMENTO, UInt8.ofNat (op <<< 4)⟩
      else
        ⟨EMPTY_EFFECT, EMPTY_OPERAND⟩
    else
      if cmd == XM_VOLUME_VIBRATO.toNat then
        ⟨INTERNAL_EFFECT_VIBRATO_COMPAT, 0⟩
      else if cmd == XM_VOLUME_SET_PANNING.toNat then
        ⟨INTERNAL_EFFECT_PANNING, pan15To255 0⟩
      else if cmd == XM_VOLUME_TONE_PORTAMENTO.toNat then
        ⟨INTERNAL_EFFECT_TONE_PORTAMENTO, 0⟩
      else
        ⟨EMPTY_EFFECT, EMPTY_OPERAND⟩
  else
    ⟨EMPTY_EFFECT, EMPTY_OPERAND⟩

/-- Encodes a Core EffectCommand into an XM volume-column byte if representable. -/
def coreEffectToVolumeColumn (cmd : EffectCmd) (allowFineSlide : Bool := true) : Option UInt8 :=
  if cmd.effect == XM_EFFECT_VOLUME then
    let v := vol255To64 cmd.operand
    some (UInt8.ofNat (XM_VOLUME_SET_MIN.toNat + v.toNat))
  else if cmd.effect == INTERNAL_EFFECT_VOLUME_SLIDE then
    let low := cmd.operand.toNat &&& 0x0F
    let high := cmd.operand.toNat >>> 4
    if low != 0 && high == 0 then
      some (UInt8.ofNat ((XM_VOLUME_SLIDE_DOWN.toNat <<< 4) ||| low))
    else if high != 0 && low == 0 then
      some (UInt8.ofNat ((XM_VOLUME_SLIDE_UP.toNat <<< 4) ||| high))
    else
      none
  else if cmd.effect == INTERNAL_EFFECT_FINE_VOLUME_SLIDE_DOWN && allowFineSlide then
    let op := cmd.operand.toNat &&& 0x0F
    if op != 0 then some (UInt8.ofNat ((XM_VOLUME_FINE_DOWN.toNat <<< 4) ||| op)) else none
  else if cmd.effect == INTERNAL_EFFECT_FINE_VOLUME_SLIDE_UP && allowFineSlide then
    let op := cmd.operand.toNat &&& 0x0F
    if op != 0 then some (UInt8.ofNat ((XM_VOLUME_FINE_UP.toNat <<< 4) ||| op)) else none
  else if cmd.effect == INTERNAL_EFFECT_VIBRATO_COMPAT then
    let low := cmd.operand.toNat &&& 0x0F
    let high := cmd.operand.toNat >>> 4
    if high != 0 && low == 0 then
      some (UInt8.ofNat ((XM_VOLUME_SET_VIBRATO_SPEED.toNat <<< 4) ||| high))
    else if high == 0 then
      some (UInt8.ofNat ((XM_VOLUME_VIBRATO.toNat <<< 4) ||| low))
    else
      none
  else if cmd.effect == INTERNAL_EFFECT_PANNING then
    let pan := pan255To15 cmd.operand
    some (UInt8.ofNat ((XM_VOLUME_SET_PANNING.toNat <<< 4) ||| pan.toNat))
  else if cmd.effect == INTERNAL_EFFECT_PANNING_SLIDE then
    let low := cmd.operand.toNat &&& 0x0F
    let high := cmd.operand.toNat >>> 4
    if low != 0 then
      some (UInt8.ofNat ((XM_VOLUME_PANNING_SLIDE_LEFT.toNat <<< 4) ||| low))
    else if high != 0 then
      some (UInt8.ofNat ((XM_VOLUME_PANNING_SLIDE_RIGHT.toNat <<< 4) ||| high))
    else
      none
  else if cmd.effect == INTERNAL_EFFECT_TONE_PORTAMENTO then
    let low := cmd.operand.toNat &&& 0x0F
    let high := cmd.operand.toNat >>> 4
    if low == 0 then
      some (UInt8.ofNat ((XM_VOLUME_TONE_PORTAMENTO.toNat <<< 4) ||| high))
    else
      none
  else
    none

/-!
### Helper Lemmas for Bounded Exhaustive Verification
-/

theorem uint8_exhaustive (p : UInt8 → Bool)
    (h : (List.range 256).all (fun n => p (UInt8.ofNat n)) = true) (x : UInt8) :
    p x = true := by
  rw [List.all_eq_true] at h
  have hmem : x.toNat ∈ List.range 256 := by
    rw [List.mem_range]
    exact x.toNat_lt
  have hx := h x.toNat hmem
  rw [UInt8.ofNat_toNat] at hx
  exact hx

theorem uint8_bounded (limit : Nat) (p : UInt8 → Bool)
    (h : (List.range (limit + 1)).all (fun n => p (UInt8.ofNat n)) = true)
    (x : UInt8) (hx : x.toNat ≤ limit) :
    p x = true := by
  rw [List.all_eq_true] at h
  have hmem : x.toNat ∈ List.range (limit + 1) := by
    rw [List.mem_range]
    exact Nat.lt_succ_of_le hx
  have hp := h x.toNat hmem
  rw [UInt8.ofNat_toNat] at hp
  exact hp

theorem uint8_pair_bounded (limitA limitB : Nat) (p : UInt8 → UInt8 → Bool)
    (h : ((List.range (limitA + 1)).all fun a =>
           (List.range (limitB + 1)).all fun b =>
             p (UInt8.ofNat a) (UInt8.ofNat b)) = true)
    (a b : UInt8) (ha : a.toNat ≤ limitA) (hb : b.toNat ≤ limitB) :
    p a b = true := by
  rw [List.all_eq_true] at h
  have ha_mem : a.toNat ∈ List.range (limitA + 1) := by
    rw [List.mem_range]; exact Nat.lt_succ_of_le ha
  have hrow := h a.toNat ha_mem
  rw [List.all_eq_true] at hrow
  have hb_mem : b.toNat ∈ List.range (limitB + 1) := by
    rw [List.mem_range]; exact Nat.lt_succ_of_le hb
  have hp := hrow b.toNat hb_mem
  rw [UInt8.ofNat_toNat, UInt8.ofNat_toNat] at hp
  exact hp

/-!
### Mathematical Theorems for Format Mapping Inverses (CODEC-05)
-/

/-- Arpeggio with nonzero operand converts to XM effect 0. -/
theorem arpeggio_core_to_xm_nonzero (op : UInt8) (_hop : op != 0) :
    coreEffectToXm ⟨INTERNAL_EFFECT_NONZERO_ARPEGGIO, op⟩ = ⟨XM_EFFECT_ARPEGGIO, op⟩ := by
  dsimp [coreEffectToXm, INTERNAL_EFFECT_NONZERO_ARPEGGIO, XM_EFFECT_ARPEGGIO]

/-- XM effect 0 with nonzero operand parses to Core nonzero arpeggio. -/
theorem arpeggio_xm_to_core_nonzero (op : UInt8) (hop : op != 0) :
    xmEffectToCore ⟨XM_EFFECT_ARPEGGIO, op⟩ = ⟨INTERNAL_EFFECT_NONZERO_ARPEGGIO, op⟩ := by
  have hex : ∀ x : UInt8, (if x != 0 then xmEffectToCore ⟨XM_EFFECT_ARPEGGIO, x⟩ == ⟨INTERNAL_EFFECT_NONZERO_ARPEGGIO, x⟩ else true) = true := by
    apply uint8_exhaustive
    rfl
  have hx := hex op
  simp [hop] at hx
  exact hx

/-- Arpeggio with nonzero operand roundtrips through XM effect conversion. -/
theorem arpeggio_roundtrip_nonzero (op : UInt8) (hop : op != 0) :
    xmEffectToCore (coreEffectToXm ⟨INTERNAL_EFFECT_NONZERO_ARPEGGIO, op⟩) =
    ⟨INTERNAL_EFFECT_NONZERO_ARPEGGIO, op⟩ := by
  rw [arpeggio_core_to_xm_nonzero op hop]
  exact arpeggio_xm_to_core_nonzero op hop

/-- Arpeggio with zero operand maps to 0 in both directions. -/
theorem arpeggio_zero_operand :
    coreEffectToXm ⟨INTERNAL_EFFECT_NONZERO_ARPEGGIO, 0⟩ = ⟨XM_EFFECT_ARPEGGIO, 0⟩ ∧
    xmEffectToCore ⟨XM_EFFECT_ARPEGGIO, 0⟩ = ⟨EMPTY_EFFECT, EMPTY_OPERAND⟩ := by
  decide

/-- 64-step volume roundtrips through 255-step core scaling. -/
theorem volume_scale_roundtrip (v : UInt8) (hv : v.toNat ≤ 64) :
    vol255To64 (vol64To255 v) = v := by
  have hbound : ∀ x : UInt8, x.toNat ≤ 64 → (vol255To64 (vol64To255 x) == x) = true := by
    apply uint8_bounded 64
    rfl
  exact beq_iff_eq.mp (hbound v hv)

/-- 16-step panning roundtrips through 255-step core scaling. -/
theorem panning_scale_roundtrip (p : UInt8) (hp : p.toNat < 16) :
    pan255To15 (pan15To255 p) = p := by
  have hbound : ∀ x : UInt8, x.toNat ≤ 15 → (pan255To15 (pan15To255 x) == x) = true := by
    apply uint8_bounded 15
    rfl
  exact beq_iff_eq.mp (hbound p (Nat.le_of_lt_succ hp))

/-- Volume slide down roundtrips from volume column. -/
theorem volume_column_slide_down_roundtrip (v : UInt8) (hpos : v.toNat > 0) (hbound : v.toNat < 16) :
    coreEffectToVolumeColumn (volumeColumnToCore (XM_VOLUME_SLIDE_DOWN <<< 4 ||| v)) =
    some (XM_VOLUME_SLIDE_DOWN <<< 4 ||| v) := by
  have hb : ∀ x : UInt8, x.toNat ≤ 15 →
      (if x.toNat > 0 then
        coreEffectToVolumeColumn (volumeColumnToCore (XM_VOLUME_SLIDE_DOWN <<< 4 ||| x)) ==
        some (XM_VOLUME_SLIDE_DOWN <<< 4 ||| x)
       else true) = true := by
    apply uint8_bounded 15
    rfl
  have hx := hb v (Nat.le_of_lt_succ hbound)
  simp [hpos] at hx
  exact hx

/-- Volume slide up roundtrips from volume column. -/
theorem volume_column_slide_up_roundtrip (v : UInt8) (hpos : v.toNat > 0) (hbound : v.toNat < 16) :
    coreEffectToVolumeColumn (volumeColumnToCore (XM_VOLUME_SLIDE_UP <<< 4 ||| v)) =
    some (XM_VOLUME_SLIDE_UP <<< 4 ||| v) := by
  have hb : ∀ x : UInt8, x.toNat ≤ 15 →
      (if x.toNat > 0 then
        coreEffectToVolumeColumn (volumeColumnToCore (XM_VOLUME_SLIDE_UP <<< 4 ||| x)) ==
        some (XM_VOLUME_SLIDE_UP <<< 4 ||| x)
       else true) = true := by
    apply uint8_bounded 15
    rfl
  have hx := hb v (Nat.le_of_lt_succ hbound)
  simp [hpos] at hx
  exact hx

/-- Fine volume slide down roundtrips from volume column. -/
theorem volume_column_fine_down_roundtrip (v : UInt8) (hpos : v.toNat > 0) (hbound : v.toNat < 16) :
    coreEffectToVolumeColumn (volumeColumnToCore (XM_VOLUME_FINE_DOWN <<< 4 ||| v)) =
    some (XM_VOLUME_FINE_DOWN <<< 4 ||| v) := by
  have hb : ∀ x : UInt8, x.toNat ≤ 15 →
      (if x.toNat > 0 then
        coreEffectToVolumeColumn (volumeColumnToCore (XM_VOLUME_FINE_DOWN <<< 4 ||| x)) ==
        some (XM_VOLUME_FINE_DOWN <<< 4 ||| x)
       else true) = true := by
    apply uint8_bounded 15
    rfl
  have hx := hb v (Nat.le_of_lt_succ hbound)
  simp [hpos] at hx
  exact hx

/-- Fine volume slide up roundtrips from volume column. -/
theorem volume_column_fine_up_roundtrip (v : UInt8) (hpos : v.toNat > 0) (hbound : v.toNat < 16) :
    coreEffectToVolumeColumn (volumeColumnToCore (XM_VOLUME_FINE_UP <<< 4 ||| v)) =
    some (XM_VOLUME_FINE_UP <<< 4 ||| v) := by
  have hb : ∀ x : UInt8, x.toNat ≤ 15 →
      (if x.toNat > 0 then
        coreEffectToVolumeColumn (volumeColumnToCore (XM_VOLUME_FINE_UP <<< 4 ||| x)) ==
        some (XM_VOLUME_FINE_UP <<< 4 ||| x)
       else true) = true := by
    apply uint8_bounded 15
    rfl
  have hx := hb v (Nat.le_of_lt_succ hbound)
  simp [hpos] at hx
  exact hx

/-- Vibrato speed command roundtrips from volume column. -/
theorem volume_column_vibrato_speed_roundtrip (v : UInt8) (hpos : v.toNat > 0) (hbound : v.toNat < 16) :
    coreEffectToVolumeColumn (volumeColumnToCore (XM_VOLUME_SET_VIBRATO_SPEED <<< 4 ||| v)) =
    some (XM_VOLUME_SET_VIBRATO_SPEED <<< 4 ||| v) := by
  have hb : ∀ x : UInt8, x.toNat ≤ 15 →
      (if x.toNat > 0 then
        coreEffectToVolumeColumn (volumeColumnToCore (XM_VOLUME_SET_VIBRATO_SPEED <<< 4 ||| x)) ==
        some (XM_VOLUME_SET_VIBRATO_SPEED <<< 4 ||| x)
       else true) = true := by
    apply uint8_bounded 15
    rfl
  have hx := hb v (Nat.le_of_lt_succ hbound)
  simp [hpos] at hx
  exact hx

/-- Vibrato depth command roundtrips from volume column. -/
theorem volume_column_vibrato_depth_roundtrip (v : UInt8) (hbound : v.toNat < 16) :
    coreEffectToVolumeColumn (volumeColumnToCore (XM_VOLUME_VIBRATO <<< 4 ||| v)) =
    some (XM_VOLUME_VIBRATO <<< 4 ||| v) := by
  have hb : ∀ x : UInt8, x.toNat ≤ 15 →
      (coreEffectToVolumeColumn (volumeColumnToCore (XM_VOLUME_VIBRATO <<< 4 ||| x)) ==
       some (XM_VOLUME_VIBRATO <<< 4 ||| x)) = true := by
    apply uint8_bounded 15
    rfl
  have hx := hb v (Nat.le_of_lt_succ hbound)
  exact beq_iff_eq.mp hx

/-- Panning slide left roundtrips from volume column. -/
theorem volume_column_panning_slide_left_roundtrip (v : UInt8) (hpos : v.toNat > 0) (hbound : v.toNat < 16) :
    coreEffectToVolumeColumn (volumeColumnToCore (XM_VOLUME_PANNING_SLIDE_LEFT <<< 4 ||| v)) =
    some (XM_VOLUME_PANNING_SLIDE_LEFT <<< 4 ||| v) := by
  have hb : ∀ x : UInt8, x.toNat ≤ 15 →
      (if x.toNat > 0 then
        coreEffectToVolumeColumn (volumeColumnToCore (XM_VOLUME_PANNING_SLIDE_LEFT <<< 4 ||| x)) ==
        some (XM_VOLUME_PANNING_SLIDE_LEFT <<< 4 ||| x)
       else true) = true := by
    apply uint8_bounded 15
    rfl
  have hx := hb v (Nat.le_of_lt_succ hbound)
  simp [hpos] at hx
  exact hx

/-- Panning slide right roundtrips from volume column. -/
theorem volume_column_panning_slide_right_roundtrip (v : UInt8) (hpos : v.toNat > 0) (hbound : v.toNat < 16) :
    coreEffectToVolumeColumn (volumeColumnToCore (XM_VOLUME_PANNING_SLIDE_RIGHT <<< 4 ||| v)) =
    some (XM_VOLUME_PANNING_SLIDE_RIGHT <<< 4 ||| v) := by
  have hb : ∀ x : UInt8, x.toNat ≤ 15 →
      (if x.toNat > 0 then
        coreEffectToVolumeColumn (volumeColumnToCore (XM_VOLUME_PANNING_SLIDE_RIGHT <<< 4 ||| x)) ==
        some (XM_VOLUME_PANNING_SLIDE_RIGHT <<< 4 ||| x)
       else true) = true := by
    apply uint8_bounded 15
    rfl
  have hx := hb v (Nat.le_of_lt_succ hbound)
  simp [hpos] at hx
  exact hx

/-- Tone portamento roundtrips from volume column. -/
theorem volume_column_tone_porta_roundtrip (v : UInt8) (hbound : v.toNat < 16) :
    coreEffectToVolumeColumn (volumeColumnToCore (XM_VOLUME_TONE_PORTAMENTO <<< 4 ||| v)) =
    some (XM_VOLUME_TONE_PORTAMENTO <<< 4 ||| v) := by
  have hb : ∀ x : UInt8, x.toNat ≤ 15 →
      (coreEffectToVolumeColumn (volumeColumnToCore (XM_VOLUME_TONE_PORTAMENTO <<< 4 ||| x)) ==
       some (XM_VOLUME_TONE_PORTAMENTO <<< 4 ||| x)) = true := by
    apply uint8_bounded 15
    rfl
  have hx := hb v (Nat.le_of_lt_succ hbound)
  exact beq_iff_eq.mp hx

/-- Panning set roundtrips from volume column. -/
theorem volume_column_panning_set_roundtrip (p : UInt8) (hp : p.toNat < 16) :
    coreEffectToVolumeColumn (volumeColumnToCore (XM_VOLUME_SET_PANNING <<< 4 ||| p)) =
    some (XM_VOLUME_SET_PANNING <<< 4 ||| p) := by
  have hb : ∀ x : UInt8, x.toNat ≤ 15 →
      (coreEffectToVolumeColumn (volumeColumnToCore (XM_VOLUME_SET_PANNING <<< 4 ||| x)) ==
       some (XM_VOLUME_SET_PANNING <<< 4 ||| x)) = true := by
    apply uint8_bounded 15
    rfl
  have hx := hb p (Nat.le_of_lt_succ hp)
  exact beq_iff_eq.mp hx

/-- Direct volume set roundtrips from volume column. -/
theorem volume_column_set_roundtrip (v : UInt8) (hv : v.toNat ≤ 64) :
    coreEffectToVolumeColumn (volumeColumnToCore (UInt8.ofNat (XM_VOLUME_SET_MIN.toNat + v.toNat))) =
    some (UInt8.ofNat (XM_VOLUME_SET_MIN.toNat + v.toNat)) := by
  have hb : ∀ x : UInt8, x.toNat ≤ 64 →
      (coreEffectToVolumeColumn (volumeColumnToCore (UInt8.ofNat (XM_VOLUME_SET_MIN.toNat + x.toNat))) ==
       some (UInt8.ofNat (XM_VOLUME_SET_MIN.toNat + x.toNat))) = true := by
    apply uint8_bounded 64
    rfl
  exact beq_iff_eq.mp (hb v hv)

/-- Extended Core effects (0x30..0x3F) roundtrip through XM effect 0x0E. -/
theorem extended_effect_roundtrip (sub : UInt8) (hsub : sub.toNat < 16) (op : UInt8) (hop : op.toNat < 16) :
    xmEffectToCore (coreEffectToXm ⟨INTERNAL_EFFECT_EXTENDED_BASE + sub, op⟩) =
    ⟨INTERNAL_EFFECT_EXTENDED_BASE + sub, op⟩ := by
  have hb : ∀ (s o : UInt8), s.toNat ≤ 15 → o.toNat ≤ 15 →
      (xmEffectToCore (coreEffectToXm ⟨INTERNAL_EFFECT_EXTENDED_BASE + s, o⟩) ==
       ⟨INTERNAL_EFFECT_EXTENDED_BASE + s, o⟩) = true := by
    apply uint8_pair_bounded 15 15
    rfl
  have hx := hb sub op (Nat.le_of_lt_succ hsub) (Nat.le_of_lt_succ hop)
  exact beq_iff_eq.mp hx

/-- Extra fine portamento Core effects (0x41..0x42) roundtrip through XM effect 0x21. -/
theorem extra_fine_porta_roundtrip (sub : UInt8) (hsub1 : sub.toNat ≥ 1) (hsub2 : sub.toNat ≤ 2)
    (op : UInt8) (hop : op.toNat < 16) :
    xmEffectToCore (coreEffectToXm ⟨INTERNAL_EFFECT_EXTRA_FINE_PORTA_BASE + sub, op⟩) =
    ⟨INTERNAL_EFFECT_EXTRA_FINE_PORTA_BASE + sub, op⟩ := by
  have hb : ∀ (s o : UInt8), s.toNat ≤ 2 → o.toNat ≤ 15 →
      (if s.toNat ≥ 1 then
        xmEffectToCore (coreEffectToXm ⟨INTERNAL_EFFECT_EXTRA_FINE_PORTA_BASE + s, o⟩) ==
        ⟨INTERNAL_EFFECT_EXTRA_FINE_PORTA_BASE + s, o⟩
       else true) = true := by
    apply uint8_pair_bounded 2 15
    rfl
  have hs := hb sub op hsub2 (Nat.le_of_lt_succ hop)
  simp [hsub1] at hs
  exact hs

/-- Unsupported/invalid XM effect numbers are safely rejected to empty effect (0, 0). -/
theorem unsupported_xm_effect_zeroed (e : UInt8) (he : xmValidEffect e = false) (op : UInt8) :
    xmEffectToCore ⟨e, op⟩ = ⟨EMPTY_EFFECT, EMPTY_OPERAND⟩ := by
  dsimp [xmEffectToCore]
  rw [he]
  rfl

/-- Empty volume column (0) produces empty effect command (0, 0). -/
theorem empty_volume_column_zeroed :
    volumeColumnToCore 0 = ⟨EMPTY_EFFECT, EMPTY_OPERAND⟩ := by
  decide

/-- Main theorem for CODEC-05: Format effect and volume-column bidirectional mapping inverse. -/
theorem format_mapping_inverse :
    (∀ op : UInt8, op != 0 →
      xmEffectToCore (coreEffectToXm ⟨INTERNAL_EFFECT_NONZERO_ARPEGGIO, op⟩) =
      ⟨INTERNAL_EFFECT_NONZERO_ARPEGGIO, op⟩) ∧
    (coreEffectToXm ⟨INTERNAL_EFFECT_NONZERO_ARPEGGIO, 0⟩ = ⟨XM_EFFECT_ARPEGGIO, 0⟩ ∧
     xmEffectToCore ⟨XM_EFFECT_ARPEGGIO, 0⟩ = ⟨EMPTY_EFFECT, EMPTY_OPERAND⟩) ∧
    (∀ (sub : UInt8) (_ : sub.toNat < 16) (op : UInt8) (_ : op.toNat < 16),
      xmEffectToCore (coreEffectToXm ⟨INTERNAL_EFFECT_EXTENDED_BASE + sub, op⟩) =
      ⟨INTERNAL_EFFECT_EXTENDED_BASE + sub, op⟩) ∧
    (∀ (sub : UInt8) (_ : sub.toNat ≥ 1) (_ : sub.toNat ≤ 2) (op : UInt8) (_ : op.toNat < 16),
      xmEffectToCore (coreEffectToXm ⟨INTERNAL_EFFECT_EXTRA_FINE_PORTA_BASE + sub, op⟩) =
      ⟨INTERNAL_EFFECT_EXTRA_FINE_PORTA_BASE + sub, op⟩) ∧
    (∀ (v : UInt8) (_ : v.toNat ≤ 64),
      coreEffectToVolumeColumn (volumeColumnToCore (UInt8.ofNat (XM_VOLUME_SET_MIN.toNat + v.toNat))) =
      some (UInt8.ofNat (XM_VOLUME_SET_MIN.toNat + v.toNat))) := by
  refine ⟨fun op hop => arpeggio_roundtrip_nonzero op hop,
          arpeggio_zero_operand,
          fun sub hsub op hop => extended_effect_roundtrip sub hsub op hop,
          fun sub hsub1 hsub2 op hop => extra_fine_porta_roundtrip sub hsub1 hsub2 op hop,
          fun v hv => volume_column_set_roundtrip v hv⟩

end Tracker.Codec
