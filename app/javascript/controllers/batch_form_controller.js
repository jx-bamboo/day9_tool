import { Controller } from "@hotwired/stimulus"

// 批量交易 / 归拢表单：地址勾选分页、选择方式、交易方向/数量模式的联动
export default class extends Controller {
  static targets = ["amountUnit", "amountHint", "token", "countField", "all", "selectedCount"]

  connect() {
    this.refresh()
  }

  refresh() {
    this.refreshUnit()
    this.refreshSelectMode()
    this.updateSelection()
  }

  refreshUnit() {
    if (!this.hasAmountUnitTarget) return

    const side = this.element.querySelector("input[name='side']:checked")?.value || "buy"
    const mode = this.element.querySelector("input[name='amount_mode']:checked")?.value || "bnb"
    const symbol = this.hasTokenTarget
      ? (this.tokenTarget.selectedOptions[0]?.dataset.symbol || "代币")
      : "代币"

    this.amountUnitTarget.textContent = mode === "bnb" ? "BNB" : symbol

    if (this.hasAmountHintTarget) {
      if (mode === "bnb") {
        this.amountHintTarget.textContent = side === "buy"
          ? "每个地址花费指定数量的 BNB 买入该代币"
          : "每个地址卖出代币，目标获得指定数量的 BNB"
      } else {
        this.amountHintTarget.textContent = side === "buy"
          ? `每个地址买入指定数量的 ${symbol}`
          : `每个地址卖出指定数量的 ${symbol}`
      }
    }
  }

  refreshSelectMode() {
    const mode = this.element.querySelector("input[name='select_mode']:checked")?.value || "selected"
    if (this.hasCountFieldTarget) {
      this.countFieldTarget.classList.toggle("d-none", mode !== "first_n")
    }

    const enabled = mode === "selected"
    this.checkboxInputs().forEach(cb => { cb.disabled = !enabled })
    if (this.hasAllTarget) this.allTarget.disabled = !enabled
  }

  checkboxInputs() {
    return Array.from(this.element.querySelectorAll("input[type='checkbox'][name$='_ids[]']"))
  }

  selectAll() {
    this.checkboxInputs().forEach(cb => { cb.checked = true })
    this.updateSelection()
  }

  clearAll() {
    this.checkboxInputs().forEach(cb => { cb.checked = false })
    this.element.querySelectorAll("input[type='hidden'][name$='_ids[]']").forEach(el => el.remove())
    this.updateSelection()
  }

  toggleAll(event) {
    this.checkboxInputs().forEach(cb => { cb.checked = event.target.checked })
    this.updateSelection()
  }

  updateSelection() {
    const checked = this.checkboxInputs().filter(cb => cb.checked).length
    const hidden = this.element.querySelectorAll("input[type='hidden'][name$='_ids[]']").length
    if (this.hasSelectedCountTarget) this.selectedCountTarget.textContent = checked + hidden

    if (this.hasAllTarget) {
      const boxes = this.checkboxInputs()
      const allChecked = boxes.length > 0 && boxes.every(cb => cb.checked)
      this.allTarget.checked = allChecked
      this.allTarget.indeterminate = !allChecked && checked > 0
    }
  }

  // 翻页 / 切换地址类型：用 GET 重新加载页面，保留除密码外的表单值
  navigate(event) {
    const button = event.currentTarget
    const path = button.dataset.pickerPath
    const params = new URLSearchParams()

    for (const el of this.element.elements) {
      if (!el.name) continue
      if (el.name === "execution_password" || el.name === "page") continue
      if (el.type === "submit" || el.type === "button") continue
      if (el.disabled) continue
      if ((el.type === "checkbox" || el.type === "radio") && !el.checked) continue
      params.append(el.name, el.value)
    }

    if (button.dataset.addressType) params.set("address_type", button.dataset.addressType)
    if (button.dataset.page) params.set("page", button.dataset.page)

    window.location.href = `${path}?${params.toString()}`
  }
}
