import { Controller } from "@hotwired/stimulus"

// 批量交易表单：按方向/数量模式更新单位与说明
export default class extends Controller {
  static targets = ["amount", "unit", "hint", "token"]

  connect() {
    this.refresh()
  }

  refresh() {
    const side = this.element.querySelector("input[name='side']:checked")?.value || "buy"
    const mode = this.element.querySelector("input[name='amount_mode']:checked")?.value || "bnb"
    const symbol = this.tokenTarget.selectedOptions[0]?.dataset.symbol || "代币"

    this.unitTarget.textContent = mode === "bnb" ? "BNB" : symbol

    if (mode === "bnb") {
      this.hintTarget.textContent = side === "buy"
        ? "每个地址花费指定数量的 BNB 买入该代币"
        : "每个地址卖出代币，目标获得指定数量的 BNB"
    } else {
      this.hintTarget.textContent = side === "buy"
        ? `每个地址买入指定数量的 ${symbol}`
        : `每个地址卖出指定数量的 ${symbol}`
    }
  }
}
