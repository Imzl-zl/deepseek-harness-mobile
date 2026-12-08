/**
 * 可推进的假时钟（测试替身）：UDP 内核的所有时间判断都走 `ArqClock`。
 *
 * 有了它，RTO 退避、快速重传、20s 保活、60s 半开这些"要等一会儿"的行为可以被
 * **一次推进**到结果，测试不睡真时间、也不会因为机器慢而时红时绿。
 */
import type { ArqClock } from '../../src/transport/p2p/udp-arq.js'

interface ScheduledTask {
  due: number
  run: () => void
  cancelled: boolean
}

export class TestClock implements ArqClock {
  private current: number
  private readonly tasks: ScheduledTask[] = []

  constructor(start = 1_000_000) {
    this.current = start
  }

  now(): number {
    return this.current
  }

  schedule(ms: number, run: () => void): () => void {
    const task: ScheduledTask = { due: this.current + Math.max(0, ms), run, cancelled: false }
    this.tasks.push(task)
    return () => {
      task.cancelled = true
    }
  }

  /**
   * 推进 `ms`；**按到期顺序**执行中途新排进来的定时任务（与真时钟行为一致）。
   *
   * 上限 10,000 次跟进，防一个"0ms 自我重排"的任务把测试挂死 —— 真出现那种形状是
   * 实现的问题，应该红而不是卡住。
   */
  advance(ms: number): void {
    const target = this.current + Math.max(0, ms)
    for (let guard = 0; guard < 10_000; guard += 1) {
      const next = this.nextDue(target)
      if (next === null) break
      this.current = next.due
      next.cancelled = true
      next.run()
    }
    this.current = target
  }

  /** 还有几个未执行的任务（断言"定时器被收干净了"用）。 */
  get pending(): number {
    return this.tasks.filter((task) => !task.cancelled).length
  }

  private nextDue(target: number): ScheduledTask | null {
    let picked: ScheduledTask | null = null
    for (const task of this.tasks) {
      if (task.cancelled || task.due > target) continue
      // 同一时刻到期的按**插入顺序**（数组顺序）执行，只严格更早才替换。
      if (picked === null || task.due < picked.due) picked = task
    }
    return picked
  }
}
