//! Module owners are registered on the UI thread before entering the callback.
//! The worker keeps a final owner until the callback and command queues release
//! theirs, including stream shutdown and retirement-queue backpressure.
use rustytracker_core::Module;
use std::sync::{
    atomic::{AtomicBool, Ordering},
    mpsc, Arc,
};
use std::thread::JoinHandle;

pub(crate) const RETIREMENT_CAPACITY: usize = 256;
pub(crate) struct ModuleReclaimer {
    register: mpsc::SyncSender<Arc<Module>>,
    stop: Arc<AtomicBool>,
    worker: Option<JoinHandle<()>>,
    #[cfg(test)]
    reclaimed_on: Arc<std::sync::Mutex<Vec<std::thread::ThreadId>>>,
}
impl ModuleReclaimer {
    pub(crate) fn new() -> (Self, rtrb::Producer<Arc<Module>>) {
        let (register, receiver) = mpsc::sync_channel::<Arc<Module>>(RETIREMENT_CAPACITY);
        let (retired, mut consumer) = rtrb::RingBuffer::<Arc<Module>>::new(RETIREMENT_CAPACITY);
        let stop = Arc::new(AtomicBool::new(false));
        let stop_worker = Arc::clone(&stop);
        #[cfg(test)]
        let reclaimed_on = Arc::new(std::sync::Mutex::new(Vec::new()));
        #[cfg(test)]
        let reclaimed_worker = Arc::clone(&reclaimed_on);
        let worker = std::thread::Builder::new()
            .name("module-reclaimer".into())
            .spawn(move || {
                let mut owners = Vec::new();
                loop {
                    while let Ok(owner) = receiver.try_recv() {
                        owners.push(owner);
                    }
                    while let Ok(owner) = consumer.pop() {
                        drop(owner);
                    }
                    owners.retain(|owner| {
                        let retained = Arc::strong_count(owner) > 1;
                        #[cfg(test)]
                        if !retained {
                            reclaimed_worker
                                .lock()
                                .unwrap()
                                .push(std::thread::current().id());
                        }
                        retained
                    });
                    if stop_worker.load(Ordering::Acquire) {
                        break;
                    }
                    std::thread::sleep(std::time::Duration::from_millis(1));
                }
                // Engine drops the stream before asking this worker to shut down.
                while let Ok(owner) = receiver.try_recv() {
                    owners.push(owner);
                }
                while let Ok(owner) = consumer.pop() {
                    drop(owner);
                }
                drop(owners);
            })
            .expect("cannot start module reclaimer");
        (
            Self {
                register,
                stop,
                worker: Some(worker),
                #[cfg(test)]
                reclaimed_on,
            },
            retired,
        )
    }
    pub(crate) fn register(&self, module: Module) -> Arc<Module> {
        let owner = Arc::new(module);
        // Blocking registration occurs only on the UI thread, never in write_audio.
        self.register
            .send(Arc::clone(&owner))
            .expect("module reclaimer stopped");
        owner
    }
}
impl Drop for ModuleReclaimer {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Release);
        if let Some(worker) = self.worker.take() {
            let _ = worker.join();
        }
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn worker_releases_final_sample_owner_and_shutdown_drains_registration() {
        let (worker, mut retired) = ModuleReclaimer::new();
        let mut source = Module::empty();
        source.samples[0].data = rustytracker_core::SampleData::pcm16(vec![12000; 100000]);
        let pcm_weak = match &source.samples[0].data {
            rustytracker_core::SampleData::Pcm16(data) => Arc::downgrade(data),
            _ => unreachable!(),
        };
        let module = worker.register(source);
        let weak = Arc::downgrade(&module);
        retired.push(module).unwrap();
        for _ in 0..1000 {
            if weak.upgrade().is_none() && pcm_weak.upgrade().is_none() {
                break;
            }
            std::thread::sleep(std::time::Duration::from_millis(1));
        }
        assert!(weak.upgrade().is_none());
        assert!(pcm_weak.upgrade().is_none());
        let threads = worker.reclaimed_on.lock().unwrap();
        assert!(!threads.is_empty());
        assert!(threads
            .iter()
            .all(|id| *id == worker.worker.as_ref().unwrap().thread().id()));
        assert!(threads.iter().all(|id| *id != std::thread::current().id()));
        drop(threads);
        let module = worker.register(Module::empty());
        let weak = Arc::downgrade(&module);
        drop(module);
        drop(retired);
        drop(worker);
        assert!(weak.upgrade().is_none());
    }
}
