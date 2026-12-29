## 0.5.1

- Storage that cannot be read at the start is read again at the next call. That happens when a push starts the app on
  an iPhone that is still locked.
- `YourGlobalApp` sends nothing until it has read whether the user switched it off.

## 0.5.0

First public release.

- `AppBackend`: sign-in, data for each user, jobs, push, purchases and what a user may use.
- `YourGlobalApp`: tells an online shop what a customer does in its app.
