import { Controller } from "@hotwired/stimulus"

// 接收地址列表：全选 / 统计已选数量
export default class extends Controller {
  static targets = ["all", "checkbox", "counter"]

  connect() {
    this.update()
  }

  toggleAll(event) {
    this.checkboxTargets.forEach(cb => { cb.checked = event.target.checked })
    this.update()
  }

  update() {
    const total = this.checkboxTargets.length
    const checked = this.checkboxTargets.filter(cb => cb.checked).length

    if (this.hasCounterTarget) this.counterTarget.textContent = checked
    if (this.hasAllTarget) {
      this.allTarget.checked = total > 0 && checked === total
      this.allTarget.indeterminate = checked > 0 && checked < total
    }
  }
}
