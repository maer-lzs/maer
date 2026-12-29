# Changelog

## v3.20 (Build 83)

**Your listening time counts only what you heard.** Every jump and every start
added up to a second to the statistics; now none does. What was counted before
stays as it is. When you turn off the sync between your devices, the statistics
show this device alone at once, not only after the next start of the app. And
Today is the new day when you come back to an open statistics page after
midnight.

**A new device set up from a backup no longer doubles your listening time.** The
time of the old device came along and counted a second time. From now on it
counts once, on all your devices, also when you go on using the old one, and a
device you restore keeps what it had already sent. This holds for backups made
from this version on; time that has already doubled stays as it is, because
nothing tells it from time you heard.

**Your podcasts sync with Nextcloud.** If your Nextcloud has the app GPodder
Sync, enter its address under gpodder Sync, also one with a folder, and tap Sign
In with Nextcloud. You allow the access on the page of your Nextcloud and need
no password in Mär. Your username and an app password work as well. When you
disconnect, Mär gives back the access it got in the browser. Then turn on Sync
podcasts via gpodder, and your podcasts and the places you stopped at go both
ways. A place from a device that was offline for a while never replaces a newer
one, and the first sync removes no podcast. If the app is missing in your
Nextcloud, Mär says so. Mär does not try a refused password again by itself,
because Nextcloud locks you out after ten failed attempts.

**The wide player bar on the iPad is calmer.** For audiobooks and podcasts it
now holds, beside the buttons for skipping and for the chapters, the speed as a
number, Up Next, AirPlay and play, and no button wears a colour. You set the
sleep timer in the full player; while it runs, the time left stands by the
title, now also in episodes without chapters. The time left keeps to one line at
every text size, and VoiceOver names it.

**The red number stands at the very top.** On every cover the number of new
episodes now stands at the top right, above the lock and every other mark, and
it stays on small covers.

**The books of an author, large and in a row.** The page of an author or a
series now shows each book with a large cover, its title and the time left, one
below the other, and several side by side on the iPad. Under the name you read
how many there are and how many you finished. On an author's page the book you
are listening to comes first; a series keeps its order. Books you finished are
now only a little paler, so you still recognise their covers. The large covers
are loaded in full size, and without a connection the small ones stand there.

**Pages take the colour of their cover.** Podcasts, albums, playlists, folders,
artists, stations and series from the Internet Archive now fade from the colour
of their picture, as books and episodes already did. A station shows its logo
as a card, without the wide field of colour around it, and an artist's page
shows the picture your server has.

**The newest episode is one tap away.** The page of a podcast has a button that
plays the newest episode, or goes on where you stopped in it. Once you have
heard it, the button is gone.

**Folders and playlists fill their picture.** With two covers a folder or a
playlist showed an empty field. Now two covers share the picture and four stand
as a grid, in the car too.

**Speeds are written as your language writes numbers.** In German you now read
1,25× in the player, in the settings, on the page of a podcast and in the car.
The button that sorts your books, podcasts and albums is black or white, and
wears a colour only while you sort or filter in another way than usual.

**A hotspot counts as cellular data.** On the personal hotspot of a phone
Mär asks before a download and says why, as it asks without Wi-Fi. What loads
by itself waits for a real Wi-Fi: new episodes, audiobooks while you listen,
the directories of the free catalogs and missing parts of a download. One
limit: iOS reliably recognizes only the hotspot of an iPhone or iPad, not
every mobile Wi-Fi router. When the Wi-Fi goes while new episodes load, the
rest waits for the next time instead of going on over cellular. The question
before the directory of a catalog names the hotspot too, with the size.

**Music says why nothing happens.** When a playlist or an album gives no
songs to play, to queue or to add, Mär now says why, for music from a server
and for the playlists on this device. When none of your music servers
answers, the page says so instead of ending as if there were nothing more.

**A list with nothing to play says so.** When you start a podcast folder, or
a playlist or routine in the car, that holds nothing to play right now, Mär
tells you instead of doing nothing.

**A further place on another device is no longer lost.** You press play on a
podcast episode or a free audiobook, and a few seconds later Mär Sync or iCloud
brings the news that you had already heard further on another device. That
place used to be overwritten by the older one here. Now what plays goes on, and
the further place is kept: it is where the title begins the next time. If it
lies more than two minutes ahead, Mär tells you that you were further along
and asks once whether to continue there or to stay here. If you
pass it, choose a place yourself or listen here for ten minutes, your place
here counts. Mark the title as played or unplayed in a list, and the mark
counts. This also holds when the news comes late, because you paused and
played on, went to another title while there was no network, or closed Mär.
A device that only stands on the title without playing no longer sends the place
it took over from another device as a new one of its own.
One case is still open: when you hear on with another device that has no network,
and then listen for a moment here with one, the later moment here wins.

**Two people, one Audiobookshelf.** If two of you share a device, or one Mär
Sync account on two devices, and each has a user of their own on the same
Audiobookshelf server, each now keeps their own places in its podcasts and
audiobooks. A title no longer jumps to the place of the other one, also when
the account of Mär Sync or iCloud on the device changed in between, and when
one of you starts an episode or a book from the server, it no longer pauses the
one the other is hearing, moves the place there or shows its title on the other
device. While your server has not said who is signed in, a place you reach in
an episode waits on this device and goes out once it has; you hear on here as
always, but what you start then still pauses the other device. What one of you
heard on the server leaves the history and the page Notices when somebody else
signs in, and is back, each title with its own date, when its owner signs in
again. The most listened shows name a podcast of the server only when you have
a place in it there or heard it on this device; until your server has answered
once, the others stand together as "Podcasts on your server, not named yet".
The time in total stays as it is, for Mär Sync counts it for the account and
not for a person.

This needs the new version on both devices. Places from a device with an older
version say nothing about who heard them; they count once your server has
answered and holds nothing later. A book started on such a device still pauses
the one here, and this one goes on at the place your server holds for you. What
was put away with another account of Mär Sync or iCloud before this version
does not say whose it is, and shows once more as before.

Music, audiobooks from a music server, radio and podcasts you follow by their
feed still belong to the account: started on one device, they pause the other.
An audiobook on Jellyfin, and an album or a playlist on a server like Navidrome
that keeps your place in it, begin at your own place there; every other of
these titles begins on the other device, for ten minutes, where the first one
stood. Free audiobooks and your own files stay for everybody on the device too.

**What you heard on the web page of Audiobookshelf counts.** You stopped a title
on one device, heard on in the web page of your server and then pressed play on
a second device with Mär. For ten minutes it went back to the place where the
first device had stopped, and your server could get that older place. Now the
later place counts. And when your server answers late, a title you went on with
from another device no longer goes back to where you took it over.

**Your places stay yours when somebody else signs in.** If your Audiobookshelf
server said who you are only while the next person was signing in, they could
begin at your places. Now those wait for you.

**Another person's Mär Sync account starts without your title.** When somebody
else signed in to Mär Sync on this device, the podcast or free audiobook you
had last stayed in the player. If they played it, it went on at your place, and
your place went into their account. Now the player ends when the account
changes, and the widget lets the title go. Your place stays with your account
and is back when you sign in again. This also holds for a book of Project
Gutenberg whose length Mär still estimates, and when Mär ends in the middle of
the sign-in. Signing in again to the same account, and your first sign-in on a
device, leave the title where it is.

**Your place on Audiobookshelf stays near the end and after "finished".** When
you paused twice in the last seconds of a book or episode, or began a finished
one again in the middle and stopped soon after, your server could end up at the
beginning. Now it keeps your place. Taking "finished" back in the middle of a
book keeps the place there too, and just before the end it marks the book as
unheard. An audiobook on Jellyfin keeps its place the same way, also one in
several files and without a network. And when another of your devices reports a
place at the very moment this one does, Mär no longer passes over it.

**A jump stays where you put it when you press play at once.** If you moved a
paused title and pressed play right away, it could go back to the place from
before, because the answer of the server was older than your jump. Now such an
answer moves nothing. A place another device leaves later still counts.

**A jump you made is not lost when you leave at once.** When a title first had
to be loaded again, or the server was slow, and you closed the title or the app
before the jump arrived, Mär went back to the place from before. Now it keeps
the place you chose.

**Skipping after a long pause starts at the right place.** If you listened on
another device meanwhile, a skip back or forward now counts from there, as
play already did. That holds in the app, on the lock screen, with headphones
and in the car. When you choose a chapter or a place right after such a skip,
playback stands exactly there.

**What you choose in another title begins there.** When you tapped a chapter or
a song in a title that was not open yet, a moment of the old place could sound
first. Now the title begins at the place you chose.

**A mark you set holds.** If the clock of your device was behind that of another
one, marking an episode or a book as played or unplayed could be undone by an
older place from there. Now the mark counts as later than every place this
device knows of.

**An older place no longer takes a title back.** When somebody signed in again
at Audiobookshelf while a title was already open at the place their server
named, an older place that came back to this device could move it there. Now
only a later place moves it.

**An older place no longer takes a newer one out of the queue.** When your
server did not answer while a book opened at the place kept on this device,
that place could go over a mark you had set meanwhile. And an episode saved to
your server could send a place from before over what you heard after it, or
over what another device played since. Now the later one waits and goes out.

**A title that does not play leaves your place alone.** When a title could not
be loaded, the place it stood at was written down as if you had just heard it.
It could then take the place of a later one from another of your devices. Now a
title that ends before you heard anything keeps its place as it was. What you
did hear is still kept, also when the title fails after a few seconds.

**A place that reaches Audiobookshelf late counts from when you heard it.** You
play an episode that is not on the server yet, Mär saves it there, and the
connection fails: your place waits with the time you listened and no longer
goes over what you heard on another device since. When another account signs in
while your history goes to the server, the rest stays on the device.

**Episodes you mark as played reach your server.** A mark you set right after
the start, before the shows were loaded, goes to Audiobookshelf too. When you
mark a whole show, all of its episodes are written down first and then sent, so
none is lost when you leave the app meanwhile. The same now holds for a single
episode whose server is slow to answer. If an episode of that show is playing,
none of the others starts after it.

**How far you are in a book stays when the server does not say.** When the
books loaded but their progress did not, a start in the car could show every
book as never heard and keep it that way on this device. Now the kept
progress stands until the server answers.

**A finished book keeps the time you finished it.** Closing it later dated it
anew in your library and took its finished mark from the list until the next
refresh. Now closing a finished book you did not move changes nothing.

**Listening positions from an earlier sign-in no longer wait unseen.** When
nobody can tell whose they are, the Audiobookshelf page shows how many there
are. You can send them to the account you are signed in with, or remove them.
A newer position on the server stays.

**What you made with a book stays, also when your server does not list it.**
When your Audiobookshelf server named fewer books than before, because your
account may see fewer, a book moved or the library was set up anew, Mär removed
the places, speeds, jumps and bookmarks it had of the others on this device. A
downloaded book then began at an old place. Now they all stay. A speed
that was removed that way comes back when another of your devices still has it.

**A Jellyfin book marked without a network keeps its mark.** When your
Jellyfin server could not be reached, Mär refused the mark "finished", and a
place it kept for later was shown as a failed sync. Now both wait and go out
once the server answers.

**gpodder learns what you hear through Audiobookshelf without a network.** An
episode of a podcast you follow by its feed as well as on Audiobookshelf went
to your gpodder server only while you were online. Now the next sync brings
the place you reached offline too, with the moment you heard it. The first
sync after the update sends such places from earlier once.

**The other device's episode is found again.** You pay for a podcast on one
device and follow its free version on another, or its feed has moved: Mär now
goes on with the same episode there also when the podcast only numbers its
episodes.

**What you hear or search again comes first everywhere.** When you listened to
a station again or repeated a search, it moved to the front only on this
device. Now it does so on your other devices too.

**A song that cannot be reached no longer stops the music.** Mär goes on with
the next one and says so in a short notice. It stops, and says why, when there
is no network or three songs in a row cannot be reached, also in Up Next. A song
that was out of reach for a moment is tried again before its turn. What you put
into Up Next stays there, also when its server does not give it.

**A chapter that cannot be loaded no longer plays another place.** When a chapter
in Up Next, or the beginning of a book you start over, could not be loaded, the
book played on from its old place, and the chapter disappeared from Up Next. Now
Mär says that it could not be loaded, nothing plays, and the chapter stays.

**Mär waits for a slow file.** When a server takes long before a file begins,
for example because it converts it first, Mär waits up to a minute, as long as
the server still answers, instead of saying that the title could not be loaded.

**Two presses on "next" go two songs on.** When you pressed twice in quick
succession, the second press opened the same song again. Now it goes past it.

**Two presses on "back" go two songs back.** When you pressed twice in quick
succession, the way back and the way on lost songs or named them in the wrong
order. Now next plays both again, one after the other.

**Next after Back goes on with your mix.** When you went back in an album, a
playlist or a mix and then on again, the song you had left came back, but the
rest of the list was gone. Now it goes on to its end. A song you put into Up
Next yourself still ends the list when you skip to it.

**A playlist goes into Up Next as its songs.** Wherever you queue a playlist
of your music server, its songs now stand there one by one.

**A downloaded album works without its server everywhere.** Shuffling it and
adding it to a playlist of Mär on this device now take the songs from the
download when the server does not answer.

**What you start while a shuffle is still drawing keeps playing.** The shuffle
no longer takes its place a moment later, and neither does a tile you tapped
before it, nor an album of a free catalog whose songs came late.

**The bar of the player lets go.** When a call or a gesture of the system
interrupts a drag, the bar no longer stays held, and VoiceOver can move it.

**What is yours keeps playing.** Switch a source off, and a title you already
began or put into a playlist still plays. For Jamendo and Musopen that ended
with the next start of the app.

**A short gap in the network no longer ends a music download.** Between two songs
Mär now waits for the network and goes on where it stood.

**The switch of a music server holds on all your devices.** Turned on or off on
the page of Subsonic or Jellyfin, an older choice of another device came back
over it. Now the later one counts, as on the page of all sources.

**A genre shelf of Project Gutenberg no longer ends early.** When one of its
subjects did not load, the books that came stood there as if they were all. Now
Mär says so and asks for the rest.

**After a start without an answer from the server, your library loads by
itself.** Come back to the app or to the network, and Mär fetches the list. Until
now you had to tap Try Again.

**A radio station no longer wears the logo of a station abroad.** Two countries
can have a station of the same name, and Mär now looks at the country too. A
logo that was already saved stays.

**Downloads do what you tell them.** Cancel, pause and delete now hold at every
moment, also between two files of a book. "Delete All Downloads" also ends
running, paused and failed downloads. A book counts as downloaded only when
every part of it is really there. Loading while you listen stays on Wi-Fi to the
last byte, never deletes downloads you started, leaves those you paused alone,
and when you chose less space, makes room the next time it runs. When the app
ends while downloads move to the new ids of your music server, none of them is
lost.

**An automatic download waits for Wi-Fi with your own headers too.** If you
send your own headers to a server, a download without Wi-Fi was shown as
failed. Now it waits and goes on by itself the next time Mär loads.

**A podcast you left stays away.** When you unsubscribed on one device while
another one was still loading that podcast, it came back there. Now it does
not. And a podcast you follow in its paid form is no longer reported as
subscribed when you add its free feed: Mär says that you already have it.

**The free version of a podcast you pay for is not loaded again and again.**
When you follow both on another device, Mär keeps only the paid one here. It
still loaded the free one at every sync, to leave it out each time. Now it
does that once after a start.

**Leaving one podcast no longer takes another one along.** Two channels of one
video site can look alike to gpodder. When you leave one, only that one goes from
your server, and when another device leaves the other one, yours stays.

**A podcast you leave while gpodder is off no longer disappears for others.**
Once gpodder is on again, Mär first asks the server whether you followed the
podcast on another device since. If so, or if the server cannot tell, it stays
and comes back here. Otherwise it is left there too. On gpodder.net it always
stays and comes back once.

**Automatic podcast downloads finish what they began.** They go on when you
leave the Podcasts tab, and stop once you left the show or switched them off
for it. They never delete the episode that is in the player, also when you
paused it. The settings of a show say why a download failed. A paused download
of an episode stays visible, and a failed one can be started again on its page.

**An episode hidden from Continue stays hidden** until you hear it again.

**Numbered episodes keep your order.** In a podcast that numbers its episodes
("Folge 412"), the list no longer turns around. A story in parts still stands
from the first part to the last.

**Podcasts are read whole.** Titles and descriptions with markup inside are
no longer cut off, and a spoken line in a transcript is no longer taken for
a comment. A feed address with a sign-in before the host is understood.

**More feeds and more of each feed.** Podcasts whose feed is written as Atom
play, and their dates are read. Of several transcripts Mär takes one it can
show. An episode waits a few seconds at most for its chapters and then starts
without them.

**Chapters that come late are kept.** They stand there the next time you open
the episode, and a chapter file that does not load is not asked for at every
opening.

**An imported place finds its own podcast.** Until now an episode of another
podcast could get it when the two had the same title. What finds no episode
stands in the summary of the import. A file from Apple Podcasts or AntennaPod
that cannot be read whole is refused instead of being read as empty.

**A busy Pocket Casts is named as such.** When Pocket Casts was overloaded or
down during an import, Mär said that it had changed its interface. Now it says
that Pocket Casts is not reachable, and you can try again later.

**A playlist with a show from one of your folders stays a playlist.** Mär
turned a playlist of podcast episodes into a folder also when one of its shows
was already in another folder, and the episodes of that show left the
playlist. Now such a playlist stays as it is, with all its episodes.

**A list an older version emptied leaves a copy.** An older version of Mär on
another device can empty a playlist of podcast episodes. This device then
keeps a copy with all its episodes.

**"Load older episodes" finds more of them.** An episode no longer goes missing
from that list because the feed gives two episodes the same id, and one that is
on the server already is recognised when its address got a new key.

**Audiobookshelf offers an episode by what it is, not by its title.** When
two episodes of a podcast had the same title, the one missing on your server
was not offered; and one the feed had renamed was offered though it was there.

**Syncing your podcasts to Audiobookshelf says what failed.** The page names
each podcast the server refused, with the reason, and says when the server
could not be read. "Load older episodes" also says when that failed, instead of
telling you that everything is on the server. And while the server has not
named all its podcasts, a missing one no longer counts as gone there.

**One podcast Audiobookshelf cannot read no longer holds back the others.** It
stays in your list with its episodes until Mär starts anew. An import, a
subscription from another device and the sync of your podcasts wait only with
that one, as long as the server still names its feed.

**A Pinchflat channel you follow is yours.** When Pinchflat had brought a
channel and you then subscribed to it yourself, it stayed in the Pinchflat
group and went away when the server dropped it. Now it becomes your own
subscription and stays.

**Pinchflat keeps what the server confirmed.** What you type while the server
answers belongs to the next try. When iOS keeps Mär from your local network,
the pages of Pinchflat and Mär Sync lead to the settings. And when you enter
another address, also only another port or http instead of https, Mär asks for
the sign-in again and does not send the one of the former server.

**The podcast pages say what is so.** The Podcasts tab no longer says there are
no podcasts before your server has answered, and offers Retry when it did not.
Folders list and count every show they hold, also premium shows, shows from
Pinchflat and shows without an episode, and the page of a folder stands in two
columns on wide screens. Episodes from Audiobookshelf open from the listening
history. The podcast search says when a feed could not be loaded, a new link for
a feed that could not be followed says why, and an import says when its file
could not be opened. Special characters in descriptions are shown as characters.

**Suggestions keep their list.** When a refresh fails, the suggestions and the
reasons below them stay. A podcast you hide or follow meanwhile does not come
back with the new list, and a new language counts at once.

**"Searching…" goes when nothing is searched any more.** When you emptied the
search field of the podcast sources while a search was running, or cut it to
one character, the line stayed for good. Now it stands only while the app
looks for what you see in the field. And when you change the countries of a
radio genre while its page still loads, it no longer says for a moment that
there are no stations.

**The page of a book.** A downloaded book shows its description and its
chapters offline, and checking a download shows how far it is, or why it
failed, and the book can still be deleted then. The list of the chapters follows the one that is playing. A book
opened from Spotlight comes to the front.

**Without the server you see only the library you chose.** After a change of
the library, books of the one before could stand there when the new one did
not load. Now the page says that it could not load. It also says so, with
Retry, when loading fails while the books from last time stand there. Books of
the new library that already stand there stay when a later load fails.

**The library and the search say what is there.** A sort order chosen while the
library loads applies at once. A title corrected on the server is also right
offline and in the device's search. The search finds podcasts of the
Audiobookshelf server without an RSS subscription. The sources of a kind of
media are named in your language.

**A list just loaded stays.** When a load and the quiet refresh on your return
to the app met, the older answer could end up in the stored library until the
next full load.

**Local files reach the shelf.** An imported or deleted book shows on the
shelf at once, files of the same name all arrive, and Mär tells you how many
files it cannot play.

**Music you hear without a network counts later.** When your Navidrome, Subsonic
or Jellyfin server was out of reach, the songs you heard counted nowhere. Now
each one waits on this device and goes to the server once you are back, with the
moment you heard it. A song the server refuses no longer holds up the others.
When nobody can tell whether a play arrived, it is not sent a second time. If
you sign in to another server or as another user, the plays still waiting are
dropped, except at the new address Mär named for your server.

**Jellyfin counts a song each time you hear it.** Until now the number of
plays there stayed at one, however often you heard the song, and the date of
the last play stayed at the first.

**Downloaded music counts on Jellyfin.** When you played a downloaded album,
playlist or song right after a start of the app, your Jellyfin server learned
nothing of the plays. Now they count there. And if you changed a playlist on
your Jellyfin or Navidrome server after downloading it, the play goes to the
song you hear, not to the one that now stands in its place.

**Two music servers no longer mix.** After a change of the server, a song no
longer plays the download of another server or shows its cover. The cover
of a download stays until the new one has arrived. If you download an album
while one of another server lies under the same number, the new one takes its
place, once your server has named its songs. If your server only moved,
nothing goes.

**Your music history survives the update of Navidrome.** Navidrome 0.64 gives
every song a new id. A song you had heard before that update stood twice in
the history once you heard it again, and the older line no longer knew its
server. Now each song has one line with its latest hearing, also on a device
that made this move with an earlier version.

**Large music libraries are complete.** A Jellyfin library with more than 500
albums shows all of them, and a long list goes into a server playlist as a
whole.

**The music page does not wait for a server that hangs.** It gives the first
albums 15 seconds, asks once more, and then says that the server takes too long.

**The pages of your music server say more.** The music page says when a part of
your library did not load, and counts your albums only once it has all of them.
The pages for Navidrome and Jellyfin say when something is not saved yet.

**A music list that breaks off says so.** With two music servers, a list
ended as if it were whole when one of them stopped answering halfway. Now the
page says so.

**What you just heard stays in front when your music server is silent.** An
album you heard on this device kept its former place in Listen Again on the
start page while the server did not answer. Now it moves up.

**Adding many songs can be repeated.** When adding a long list to a server
playlist breaks off, the next try sends only the rest. And a server that does
not answer no longer looks like an empty playlist.

**Changes to a server playlist show at once.** A copy of a server playlist
also holds the songs you just added, and its picture follows the change.

**A playlist you emptied on your server frees its space here.** If you keep a
playlist of your music server on this device and the server says that it is
empty now, its download goes when you open the playlist. When the server does
not answer, or its answer cannot be read or is not whole, everything stays.
Songs you also keep with an album stay in any case.

**Playlists and lyrics show what is so.** A renamed or deleted playlist and a
removed title change on the open page at once. A new playlist closes the sheet
that asked for it. An album whose songs do not load no longer lands in a
playlist as one entry. Lyrics belong to their server, and a song is asked about
again once you turn the online lookup on. Refreshing without a network no
longer takes covers away.

**Lyrics do not go missing over one bad moment.** A song no longer counts as
one without lyrics because the server did not answer once. And a song without
an artist and a title is no longer asked for anew after each start when the
server has already said that it has no lyrics for it.

**Your Jellyfin server converts a song only once.** When it has to convert a
file for your device, it began to do so twice at every start, which could hold
up the first sound. Now it begins once.

**A sign-in page is never taken for a song.** When your access to Jellyfin is
gone and a sign-in page or a message answers in place of a song, Mär keeps
nothing of it, and a download ends at once instead of going through the whole
album.

**The rows of the music tab fit the screen.** The tiles of your albums and of
Recently Played had one fixed width. Now they take the same width as the
other rows, on iPhone and iPad.

**The popular readings of LibriVox are complete.** When you chose several
languages, the full list left titles out. Now it shows the titles of every
language, and when one language cannot be loaded, the list says so and Retry
asks again.

**The open catalogs name a title the same way everywhere.** A title of
LibriVox, Jamendo or the Internet Archive is now called in the player and on
the lock screen as on its tile. For a song of the Internet Archive the player
names the license of its release.

**Titles you opened keep their cover.** After a restart, titles of LibriVox and
Jamendo stood without their picture. Now they keep it.

**The popular titles of a catalog stand at once.** They no longer wait
until the whole collection is loaded. The mixed row on Start keeps its order
while you look at it, and the language of your device stays on the list of
content languages.

**Gutenberg gets a second chance.** Its search sometimes takes minutes. When it
does not answer after a few tries, the page says so and Mär asks once more a
minute later. A shelf that failed is not asked again at every visit, and Retry
asks at once.

**New Gutenberg books find their place.** The order by popularity is gathered
again every 30 days. Before, new books stayed at the end for good.

**A catalog that loads stays on Wi-Fi.** When the Wi-Fi goes away in the middle,
loading stops, keeps what it has and goes on from there the next time you open
Mär or the catalog on Wi-Fi. The monthly renewal, which used to begin again from
the start, does the same, and the titles that are new that day arrive meanwhile.
Where nothing was there yet, Mär asks before it uses cellular.

**A free catalog says what did not load.** When a next page fails, the page says
so and offers Retry, and so does a page on which only some of the genres or
decades arrived, the genres of the Internet Archive's music or the new readings
of LibriVox among them. The radio play charts and the row of old records can be
loaded again; the charts also load by themselves when the network is back. When
a feed cannot be loaded, subscribing to it from a catalog says so.

**A damaged list of the open catalogs is made anew.** When the file on this
device was broken inside, the start page and the catalogs could keep nothing
any more. Now Mär finds that at the next start and loads the titles again.

**A catalog follows a new choice of languages at once.** When you changed the
languages while a catalog was loading, the old ones could stay. The radio
plays of the broadcasters now also ask for a language you add later.

**A title says when its source is switched off.** A title of Jamendo or Musopen
whose source you switched off used to count as gone. Now it says that the source
is off, blames no connection and offers no Retry.

**A source you switched off is not asked for its catalog.** A page that is
still open asks for nothing any more and says that its source is switched off.
Switched on again, the page loads by itself.

**A source you switch off is asked for no new lists.** A request that was still
waiting for its turn, or for a second try after an error, used to go out even
when you had switched its source off meanwhile. Now it is dropped, and the
search does not call that an error. A shuffle that meets such a source says that
it is off.

**A link does not go around your settings.** A shared link to a title no
longer asks a catalogue you switched off.

**A cancelled LibriVox import is silent.** When you cancelled an import and
started another one, the page of the new book could say for a moment that the
library could not be reached. Now it does not. And when Mär cannot look up
the folders of the library you chose, it names the reason.

**"Public domain" has one wording.** The open catalogs said "Public domain in
the USA" in one place and "Public domain" in another. Now both say "Public
domain". Where only the source claims it, "(per source)" stands behind it.

**Small things in the free catalogs.** The page of a title shows its title and
author the same way from the first moment. And a note that a shuffle found
nothing stays in your list when somebody else signs in to Audiobookshelf.

**The radio shows the stations of the country you chose.** After a change of the
country the stations of the old one no longer stay when loading fails. The row
says that it loads or could not be loaded, with Retry. A country you chose
without a connection loads by itself once there is one.

**The radio keeps to its switches.** With the radio catalog switched off, no
station name is sent to Radio Browser any more, not for a logo either. The
rows of the catalog are gone then, and they load as soon as you switch it on
again. A genre page and the list of countries load by themselves when the
connection returns, and the list of countries offers Retry.

**A station wears its own logo.** It no longer shows the logo of a station
of the same name in another country, and the player no longer keeps the logo
of the station before. A logo that is gone makes room for another one, and
an outage no longer counts as "no logo".

**My Stations follows you.** The stars and the row change at once when you
change a favorite on another page, and a station you listen to for hours
stays there, however rarely you start it.

**The stations you hear most are yours.** When another person signed in to Mär
Sync on this device, the Most Played row still showed the stations of the one
before. Now each account finds its own again.

**Start over with Mär Sync.** When data at Mär Sync cannot be read, you can
start over with the data on this device, also when a device you no longer have
left data there. Mär asks first and says what will be gone. Only what cannot be
read is written anew.

**Mär Sync says when something at the service cannot be read.** If your
listening progress, your playlists or your favorites and settings are damaged at
the service and this device has no copy of what was there, it sends nothing of
them until another of your devices brings them back or you start over. The page
Mär Sync now says so and names what is affected; before, it only said that sync
is in use.

**Sync switched off means off at once.** If another device was playing when you
switched sync off, its title stayed in the bar at the bottom, and pressing play
could still go to its place. Now both end with the switch.

**With iCloud off in Mär, nothing goes over iCloud.** Until now the headers
you set for a server went into the iCloud keychain even with the switch off,
and a change that was waiting could still go out. Turning iCloud off, or
signing in to Mär Sync, also took the sign-ins of your paid podcasts out of
the iCloud keychain that your devices share. Now this device keeps its own,
and what is already in iCloud stays there for the others. When you turn
iCloud on again, the newer sign-in counts.

**The iCloud switch says what it carries.** The text below it names
listening positions, statistics, Mär playlists, subscriptions, settings, the
logins of private feeds and the custom headers of your servers.

**Settings hold.** A choice you make on one device is no longer undone by an
older one from another. This holds for podcasts, sources, rows, content
languages, appearance, playback and music. Turning on Audiobookshelf or gpodder
for podcasts turns the other one off on all devices that sync, and the later
choice wins.

**Sync reads a new kind of episode name.** Some podcast feeds give their
episodes no identifier of their own, and Mär names such an episode by the
address of its audio. A later version will sync such an episode under a short
code when its address holds an access. This version already understands the
code, so your places, playlists and choices stay together when one of your
devices is updated before the others. This version sends such a code only where
another device already stored one.

**Sync reads sealed podcast addresses.** The address of a paid podcast often
holds your personal key. A later version will send such addresses to Mär Sync
sealed, so that only your devices can read them. This version already opens
them, so your podcasts arrive when one of your devices is updated before the
others. If a device cannot open them because it signed in with another
password, the page Mär Sync says so. What this version sends stays as it is.

**If your server redirects to another name, Mär needs the new address.** Say you
entered `example.org`, and your server sends every request on to
`www.example.org`. Until now that worked for music. Now Mär stops there and
tells you where your server redirects to, in the settings, on the page of your
books and, with one music server, on the page of your music, with the folder
where it has one. If that is your server, enter this address and sign in. For
podcasts over gpodder or Nextcloud, Mär says this when it syncs. Until then your
sign-in, your downloads and the places that wait to be sent stay. The same name
at another port, and the way from http to https, go on as before. A sign-in page
in front of your server, such as Authelia or Cloudflare Access, is not taken for
a new address.

**A server that moved keeps everything on this device.** When your server
redirects to a new address and you enter the one Mär names, your downloads, Up
Next, history and positions stay and play, also without a network. Before, Mär
took it for another server. Any other address counts as another server. On
Audiobookshelf and Jellyfin your places and your history go along there too,
when both name the same user.

**The password you type for a new address counts at the first try.** When you
entered the new address of a music server or a gpodder server and typed the
same password again, Mär emptied the field without a word, and you had to type
it twice. Now what you type counts. A password that only stood in the field
still goes to no other server, and the page says why the field is empty.

**An old sign-in to Audiobookshelf without encryption connects again.** If you
signed in long ago to a server at an address with http, Mär could stop
reaching it after an update, without a word. The server you are signed in to
now goes on. A new or changed address still asks first.

**Your sign-in for music stays with your server.** The password for
Jellyfin and the sign-in for Navidrome, Subsonic and other servers of that kind
no longer follow a redirect to another server or to an address without
encryption, neither for lists and covers nor for songs and downloads. A cover or
a song kept at another server is fetched there without the sign-in. Where the
other server would get the sign-in, the song does not play, and Mär says why.

**The token of your Pinchflat server stays with it.** When the server
redirected to another host, Mär followed and handed the token in the address
on. Now the request ends there. The page of the podcast sources says which
name the server redirects to; your channels and the sign-in stay as they are.

**Covers are asked without your sign-in.** Pictures from Audiobookshelf and
Jellyfin no longer carry your access in their address. Only when your server
refuses a picture does the sign-in go along, and to that server alone.

**Streams from Jellyfin keep your sign-in out of the address.** It no longer
stands in the address of streams and downloads, so it does not appear in the
log of a server in between.

**A password in your server's address no longer stands there.** If your
Navidrome or Subsonic server is behind a password you typed into its address,
Mär now keeps it in the keychain of this device and sends it as before. The
address on the page, the covers it keeps and everything that travels go
without it. A new address forgets it.

**No password stays where it does not belong.** A server address you typed
but did not sign in with is kept without the password in it. The address of a
paid podcast you exchanged for its free feed is deleted from the settings.
And a message about new episodes names a podcast without a title by its
server instead of its whole address, which can hold a key.

**The password of a radio station stays on this device.** If you entered a
station with a name and a password in its address, they now lie in the
keychain of this device, and your other devices get the address alone. There
Mär tells you when the station asks for a sign-in, and you enter it in the
settings under Radio. Please update all your devices: one with an older
version loses the password of the station as soon as this one has moved it.
The password goes only to the server you entered it for: when another device
gives the station another address, Mär asks for it anew. Before a new one goes
unencrypted over http across the internet, Mär asks whether it may. Save the
sign-in with both fields empty, and it is gone.

**The sign-in of your own station has a page.** The password field stays in
reach at the largest text sizes too, and when the sign-in could not be stored,
the page says so and stays open.

**A cover no longer takes an access along.** Some feeds name a cover whose
address holds a key or a login. Such a cover no longer goes to Audiobookshelf
with its podcast, unless you let private feeds go there, and one with a login
never does. It no longer travels with a playlist either.

**A paid podcast stays encrypted.** Some servers send a feed on from https to
http, where anyone on the way can read along. If the feed carries your sign-in
or a key in its address, Mär no longer follows there, unless you allowed that
server without encryption. The show says so, and its episodes stay. Open feeds
go on as before.

**A private feed arrives on your other device.** When its login came while
Mär was already asking the feed there, the feed stayed under "Not followed
yet" and asked for a sign-in. Now Mär asks it once more by itself.

**A feed that has no encryption says so.** Mär loads feeds of other servers only
over https. When you add an address with http and its server has no https, Mär
now gives that as the reason, and for an address with https it names a
certificate that is not right. Before, it asked you to check the address and the
login.

**Adding a private feed asks only when it has to.** Mär asked whether to send
the login without encryption also for feeds it always reaches encrypted. Now it
asks only for a feed on your own server that is reached over plain http.

**Removing the login of a feed leaves your server alone.** When you had allowed
your Pinchflat server or another source without encryption and removed the login
of one feed from the same address, that server lost your permission too. Now it
keeps it, and so does another feed on the same server.

**A private podcast keeps its permission when you sign out of a server.** When
both live at the same address without encryption, signing out of the server
also took the permission from the podcast, and it waited until you were asked
again. Now it keeps it as long as its login is stored, also when you enter
another address for the server.

**The address of a private episode stays hidden.** A private podcast can carry
your access in the address of an episode. Where another device had already
hidden it in the sync, changing the speed of that episode could write it there
in the open again. Now it stays hidden.

**Addresses never show a value.** Where Mär shows the address of a podcast or a
station, you see the server, the path and the names of what follows, with dots
in place of every value. Where the path itself can hold a key, you see the
server alone. Before, only values with a known name were hidden.

**After you sign out, the headers of a server stay with it.** If you signed
out and then set up a server at another address, the custom headers of the
first one showed there and moved along with the sign-in. Now they stay with
the server you entered them for. When you change the address of a server you
are signed in to, they still move, but only once the sign-in there worked:
after a failed one they used to stand at the new address, and the server
before had none. And an emptied value no longer deletes its header. Swipe the
row to delete it.

**A page shows what is there, and says what is not.** Start says that it is
empty only when none of its rows holds anything. The search finds the free
books when you change to Audiobooks, and offers to try again when no source
answered. The library says when a server failed, also beside other books,
and Browse says why a source is empty. After you sign in to Audiobookshelf
the libraries appear at once, also in the first steps. Start and the page
behind Listen Again show a changed radio station at once.

**Mär says what is missing.** When a source does not answer a search, when a
country is missing among the stations of a genre, or when the books came and
your progress did not, a line says so and offers Retry. A check of a complete
download now answers, and the page of your podcasts says when all of them are in
folders. The statistics no longer claim to come from Audiobookshelf.

**Messages say what really happened.** When a song is skipped, Mär no longer
reads "Playback error" while the music goes on. When your Audiobookshelf server
left out a single podcast, the server no longer counts as unreachable. A change
your Nextcloud did not keep, and a sign-out it does not know of, are named as
that. VoiceOver says "Pause Download" and "Check Download" at a download.
The sign-in to Audiobookshelf no longer warns that playback ends when a token
expires, because Mär renews it, and what travels between your devices is said to
go over iCloud or Mär Sync.

**Messages say what you can do next.** When a source is off, Mär tells you
where to turn it on, also on the audiobooks page, which called the library
empty. At a free catalog, a title of one or a shared station, one tap leads to
the switch, and the page loads by itself once the source is on. A row in the
settings that stands without a source leads there too. When a podcast, a file or
a song could not be added, it says what to try, and when your listening history
cannot be read, that nothing was deleted. Before Mär removes places from an
earlier sign-in, it says that they cannot be brought back. French says all of
this too, Spanish and Italian follow.

**A longer notice shows more of its text.** The notice above the mini player
and in the full player stood on one line, and on a small iPhone a longer
sentence was cut. Now it takes two lines.
And at the largest text sizes the symbol in the mini player no longer stands
over its edge when nothing plays.

**VoiceOver says whether your server answered.** After Sign In, Test connection
or Sync Now on the pages of Jellyfin, Subsonic and gpodder, VoiceOver speaks the
answer, and the page scrolls to it. Before, it stood below the buttons in silence.

**Easier to read and to hear.** The buttons for downloads and for clearing a
search have names for VoiceOver, and the second lines on the page of the
external sources are no longer pale. The track numbers and the ring of a running
download grow with the text size. A source that does not answer no longer holds
the other results of a search.

**Siri knows your shows and stations.** Siri finds a subscribed show also when
the question starts the app, and names a station as Mär shows it. This concerns
iOS 27. The widget names a station that way too.

**New books show up in the device's search right away.** Books that were new
in your library could appear there one load late, and books found when you
came back to the app only after the next full load. This concerns iOS 27.

**An empty library leaves the device's search too.** When you changed to a
library without books, the books of the one before could stay in the search.
This concerns iOS 27.

**The play button stays where it is.** On the page of a book or an album the
button moved down when the details arrived. Now what the list already knows
stands there from the start.

**A notification the system does not take holds up nothing for long.** Until now
the refresh of your podcasts could wait for it without an end. Now it waits a
few seconds at most.

## v3.11.8 (Build 80)

**Signing in to a music server no longer ends the app on iOS 18.** When you
tapped Sign In for a Navidrome or another Subsonic server, the app could close
by itself. The way every sign-in takes is mended, so the other servers cannot
meet the same mistake, and marking a whole podcast as played cannot either.
Everything you have set up stays as it is.

## v3.11.7 (Build 79)

**Podcasts from Audiobookshelf no longer end the app.** With the podcasts of
your Audiobookshelf server switched on, the app could close by itself right
after every start. It now starts and shows them. The same mistake stood in
four more places, among them the radio stations by country and the popular
audiobooks, and is gone there too.

## v3.11.6 (Build 78)

**What you start is what plays.** When you open a title right as the app
starts, the last one you heard no longer moves in front of it. A playlist,
routine or shuffle that loads slowly no longer replaces what you started in
the meantime, and one slow podcast feed no longer keeps a routine on old
episodes. An episode you heard to the end starts from the beginning, also
from the car, the widget, with Siri and from Up Next. A title that could not
be opened no longer clears the one you tapped right after it, and when you
lose the network while a title loads and tap another one, the mini player no
longer names a title that never played.

**A tap by mistake keeps a title finished.** Tapping a finished title starts
it over, and that took "finished" away on all your devices before you heard
anything. Now it counts from the first second you hear. If you leave the
title before that, it stays finished everywhere, and a book or episode you
start from the beginning keeps its old place. The same holds when you open
a finished book at one of its chapters, also with a double tap. Marking a
title as unheard still counts at once.

**Your place stays.** A jump back without a network is kept, also after you
quit the app, and reaches the server later. With a poor network, playback no
longer jumps back a few seconds after a restart of the app. A book you leave
while it still loads no longer shows 0 % in your library, and one you start
over right after its end no longer counts as finished without a network. An
episode you finished of a podcast you no longer follow does not return to an
older place on your other devices. Two quick jumps on a slow connection end at
the second one. A jump into a part that has not loaded yet is no longer lost
when you press play meanwhile: playback waits and begins there, or Mär says
that it could not be loaded. A chapter or song you tap in a paused title
begins at its place. Before, a moment of the old place could sound first, and
after a pause of some minutes the title went back there. While Mär moves
to a newer place from another device, it no longer sends the older place from
here, also when that place cannot be loaded at once. If it still cannot be
loaded once you have listened here for a minute, Mär stays where you are, and
your place counts. If you quit the app before that, the next start begins at
the newer place. When your network returns and another device went further
meanwhile, Mär goes to that place and no longer writes the older one from here
over it. When you jump while a title plays and leave it before a slow stream
has followed, that place is kept too.

**The audiobook tab no longer freezes on iOS 18.** When you scrolled down,
opened a book, saved and played it and went back to the tab, Mär could stop
answering until you quit it. Home, Music and Radio are built the same way and
have the same correction.

**Titles you leave no longer hold up the next one.** When a server stops
answering, titles you opened there and left kept waiting for it. After enough
of them nothing loaded for some minutes, not even a download. Now a title you
leave stops asking at once.

**A title of unknown length keeps its place.** Some podcast feeds name no
length for an episode, or too short a one, and some files name none either.
Such an episode counted as heard as soon as you paused it, and opened again it
began from the front; a book was sent to its server as finished. Now it goes on
where you stopped, and is finished only when you heard its end or marked it.
One you paused before this update still counts as heard, so it begins from the
front once more.

**A finished download played again leaves another device its place.** When
you play a downloaded book or episode again that this device knows as
finished, Mär starts at the beginning and asks the server before it writes
that. If you went on listening on another device meanwhile, playback
continues there; before, that place was lost.

**Downloads from Jellyfin and Subsonic leave another device its place.** A
downloaded Jellyfin book, or a downloaded Subsonic album or playlist, sent
its old place to the server as soon as you opened it, also when you had gone
on listening on another device. Now Mär asks the server first, as it does
for Audiobookshelf. Without a network your place waits and goes out later.

**A book no longer leaves out a part.** When one file of a book could not be
loaded and the message came late, playback could go on with the next file
without a word. Mär now goes back to that file, and stops with a hint if it
still cannot play it. And when two files in a row cannot be loaded, your
place stays where it was instead of moving to the next file.

**A title that could not be loaded starts again.** After such a failure a
second tap did nothing; now it loads the title again. A failed download you
delete can be loaded again with one tap.

**The sleep timer keeps counting.** Choosing the end of the chapter at a
place without a chapter froze a running timer, and playback never stopped.
The timer also keeps running when you quickly open another title.

**Small things in the player and the car.** Two quick skips on the lock
screen or with your headphones now add up. The speed menu marks 0.8× and
1.1×. In the car, a page that loads late no longer covers the one you
opened.

**Nothing of one account reaches another.** When another user signs in at the
same Audiobookshelf, Subsonic or Jellyfin server, a title begins at their own
place, no longer where the user before stopped; that place stays on this
device and is there again when they sign in. The same holds for the title that
waits in the mini player and the one it names as heard last, and also when
the other user signs in under another address. A last title from
before this update leaves the mini player when another user signed in since
and the server does not know its place as yours, unless you opened or played
it yourself. What this device kept or had
not sent yet before this update belongs to the user signed in when you first
open it, and is sent to their account; only where another user signed in at
that server in between does the server have to know it first. If nobody was
signed in then and Mär cannot tell who was before, the places stay usable on
this device, and nothing from before is sent by itself. A list of songs
that arrives after you changed the Subsonic server no longer gives the new server's
songs the covers of the old one, and starred albums and songs on their way
into a playlist stay with the account they belong to. The same holds for the
songs of a Subsonic or Jellyfin playlist or album that load while you change
the account. When you switch the user or server of Subsonic or Jellyfin, the
position of the title still playing no longer goes to the new account. A
download of an account you leave ends, and never counts for the next one.
The same Subsonic or Jellyfin account under another spelling, such as https
instead of http, is no change of account.

**What was not sent yet waits for its person.** Progress and played marks of
the user before that were not sent yet are no longer deleted; they wait on
this device until that user is back. The same holds for a played mark and a
bookmark that were still on their way when the user changed. Progress that
waits to be sent no longer goes to another user's account when the server did
not say who signed in: it waits and is counted under Pending Updates. The
place in a Subsonic playlist that was deleted no longer waits there forever.
Bookmarks made offline go only to the account they were made with, also after
you were signed in at another server in between. When your Audiobookshelf
server gets a new address and you sign in there as the same user, what was not
sent yet is sent there, also when somebody else signed in there before you; a
newer place on that server wins. When your Jellyfin
server gets a new address and you sign in there as the same user, your places
in albums and playlists stay. After a change of
the iCloud account, changes that were waiting stay out of the other account.

**A crash while signing in to Audiobookshelf no longer mixes two sign-ins.**
Mär could keep the address of the new server beside the access to the old one.
Now the sign-in before stays whole, and you sign in once more. The access to
one server never goes to the other.

**Signed out stays signed out.** When you signed out while a server was still
answering a sign-in, its late answer signed you in again. This happened with
Audiobookshelf, Mär Sync and Pinchflat. Now the late answer does nothing, and
of two sign-ins the one you started last counts.

**A sign-in to Mär Sync that could not be stored leaves your private podcasts
alone.** When the keychain refused a new sign-in or a new password, the sign-in
before stayed, but the key to its private podcasts was already replaced. Now
both stay together.

**Pinchflat leaves your own channels alone.** When you followed a channel
yourself and then connected a Pinchflat server that has the same channel,
Mär moved it into the Pinchflat group, and it went away when the server
dropped it. It now stays your subscription, with the sign-in you gave it.
Channels that are in the group already stay there. When you disconnect the
server or change the Mär Sync account while its channels are still being
added, no more come in, and the password kept is the one the server was
asked with. After a change of the account the channels come in when you open
Podcasts, once what the new account follows itself has arrived; before, that
took a restart or Connect.

**An episode you play again does not jump back to heard.** When you marked an
episode from Audiobookshelf as heard without a network and then listened to it
again, here or on another device, the waiting mark went over the newer place
once the network was back. Now the later of the two counts. The same holds for
a book, when your server already had the title as finished, and for a title
you mark as unheard without a network: neither is lost behind that mark. And
a book or episode you finish without a network no longer goes back to
finished when you began it again on another device in the meantime.

**A change of the Mär Sync account keeps its order.** A paused title, and
one you open right after the change, stay in the player, and a title that
fails to open no longer changes the last title of the new account. The mini
player no longer names the title the person before heard last. What you
listen to right after the change is no longer lost when the app ends at that
moment. Subscriptions still being taken over, sign-ins of private podcasts and
recent searches no longer land with the other account. The same holds for a
title you marked as finished or heard to its end right before the change, also
in the player, and for the place in an album of the free catalogs that was
still loading.

**Mär Sync recovers by itself.** A service that was set up anew gets your
playlists, subscriptions and settings back, and what you deleted stays
deleted. When the service gets a new key, your listening history, playlists,
subscriptions and settings stay on this device and go up again. A damaged
document at the service is replaced by the last readable one, never by a
smaller state. The Mär Sync page shows the account you are signed in with
and says at once when syncing stops, also when the service gives no answer.
When your iCloud storage is full, the sync history says so. Deleted search
terms no longer come back in another spelling. When you hide a show you do
not follow on two devices, both stay hidden, and the row leaves it out at
once.

**Listening statistics from before a new install stay.** When iCloud or the
Mär Sync service did not answer for two minutes after a new install, or the
app ended before that, this device's statistics there were replaced by the
little it had counted since. Mär now waits for the answer and adds both. It
also waits when you sign in to another Mär Sync account or go back from it to
iCloud, and then keeps the larger number for each day and title. When a part
of the statistics cannot be read on this device, what iCloud or the service
still holds of it takes its place.

**gpodder keeps your podcasts.** Mär no longer removes podcasts from your
gpodder server because of an unsubscribe from long ago, and a feed you
unsubscribe no longer comes back. Unsubscribing the private address of a
podcast on one device no longer removes its open address on another. The
first sync after this update removes no podcast anywhere; one you
unsubscribed shortly before may come back once. With the switch for premium
feeds off, an episode whose audio address carries a key is no longer
reported to the server; the show itself still syncs. Nothing of an account
you left is written afterwards, and a Mac signs in as Mac. When you change
your Mär Sync account while gpodder syncs, no podcast of one account reaches
the other, and unsubscribing in one account removes nothing from the gpodder
server of the other.

**Sign-ins stay where they belong.** Passwords go only to the server they
were entered for, also when it redirects. Passwords that earlier versions
kept inside a server address move to the keychain. Changing the account of
Subsonic, Jellyfin or gpodder stops and says so when the keychain does not
release the old sign-in or does not take the new one. A changed sign-in of a
paid feed reaches your other devices right away. Uploading an audiobook goes
on when the sign-in expires on the way. A custom header you are entering no
longer disappears while you scroll or add another one. When a server moves
to a new address, signing in there sends exactly the custom headers on the
screen, and they are saved once the sign-in worked. A server that already has
headers of its own keeps them, and a sign-in that is refused leaves none
behind. A server that does not answer is no longer reported as a missing
internet connection.

**The log no longer holds the address of a private episode.** Some private
podcasts name an episode or themselves by their address, and it can contain
your access. Such an address could appear in the device's log; Mär now
writes a short code or only the name of the server there instead.
Notifications about new episodes no longer contain the address of a private
feed either.

**Books leave the device's search after you sign out.** When the system's
search did not answer, the books of a server you had signed out of could
stay in it. Mär now goes on after two minutes without an answer and removes
the books later, also after a restart of the app. This concerns iOS 27.

**An episode saved to the server while you listen stays with its account.**
After another person signs in at the same Audiobookshelf, nothing more goes
to that episode by itself; what you heard stays on the device. Subscribing,
syncing your subscriptions to the server, an import and a refresh end with
the account they began for, too. An import, a mark or a subscription that
stops because the account changed now says so.

## v3.11.5 (Build 77)

**Books from Audiobookshelf 3.0 keep playing.** From 3.0 on, the server
gives an access that expires after an hour. A book that played longer than
that could stand still after a jump, after a pause or when it needed its
next part, although the player still showed it as playing, and a book of
many files could stop at another place than the one you chose. Mär now
fetches the renewed access and goes on at the same place, with your speed
and your sleep timer.

**A late answer no longer reaches another account.** When you changed the
server or the account while a request was still on its way, its refusal
could be answered with the access of the new account, or put the new
sign-in in doubt. Such a request now ends with the sign-in it belongs to,
and a position you reached with one account is no longer written to the
next one; it stays on this device.

**A server that cannot be reached is not a refusal.** When the renewal of an
expired access got no answer, for example without a network, Mär could say
that your sign-in had expired. It now asks again later and keeps you signed
in; only a refusal by the server itself asks you to sign in again.

**After the server's update to 3.0, Mär says what happened.** The update
ends the sign-ins of older servers. Mär then says that your server was
updated and asks you to sign in once more; your downloads and your listening
progress stay.

## v3.11.4 (Build 76)

**A stop reaches the server at once.** When you stop while the player is
just writing its position, that write now finishes and your stop's position
follows it to the server. Before, the stop broke the write off, and the
position waited on the device until the next start, so another device
resumed from the older place in the meantime.

**Mär Sync asks less while you listen.** While something plays, Mär no
longer fetches what the open connection to Mär Sync already brings it:
its regular check reads only what the connection does not announce. When
the connection drops, the next check reads everything again, and returning
to the app reads as before.

**The free catalogues load in the background at a cold start.** The kept
stock of a catalogue (up to 13 MB) is read off the main thread; a row or a
page that waits for it shows its loading placeholder instead of standing
empty, and no shelf asks the network while the stock is still loading. The
bars of the free catalogues follow each answer of the index instead of being
built anew from all of them, and are written once per turn. Project
Gutenberg music appears on Music and on the Browse page once its stock is
read, without a restart; its own row on Music shows the loading placeholder
meanwhile.

**Switching tabs draws only what changed.** A switch between tabs no
longer makes Start, Music and Radio draw again behind the tab you see, and
Start and Music no longer read the rows of what you heard each time they
are drawn: they read them after a listen, a removed tile or a new album,
and show the last state until then. The settings of Start, Podcasts, Music
and Radio come in through a thin shell around each tab, so a switch no
longer counts as a change of the tab; a changed setting still shows at once.

**A private feed asks before its login goes unencrypted.** A feed on your
own server reached over plain http across the internet sends its login only
after you allowed it once for that server address (scheme, host and port),
as a server's sign-in already asks. Adding a feed and saving its login ask
first, and a no saves nothing and says so. The Pinchflat import asks once
per address; a no adds those feeds without their login and says how many.
A show that waits for your consent says so and offers the question. At home
and in your mesh nothing asks. A feed that had its login before this version
keeps working, from its first refresh on, and also when the iPhone was
locked at the start; a login saved on this iPhone after the update asks like
every new one. If your feed logins travel over Apple, through the iCloud
keychain, each server address asks once after the update, also for a login
you had before, because such a login may come from another device. Removing a
feed's login forgets the consent.

## v3.11.3 (Build 75)

**Switching to Start no longer stalls.** The entry "Switching tabs is
calmer" of 3.11.2 did not meet the stall: its change was real but small.
Every switch to the Start tab still held the app for close to a second
with a large podcast library, because Start looked up the show of each episode you had begun
by going through every episode of every show. It now finds it in a table,
and a switch back to Start within a minute, with nothing changed, shows
the rows it already has. A switch after a minute, or after something
changed, updates the rows as before.

**Switching between tabs is lighter.** A switch to Podcasts or Radio no
longer computes the tab again when nothing changed, and Radio still loads
its rows from the station directory after a minute. The podcast tab, which
stays ready behind the others, no longer goes through all your shows
every time it is drawn, which happened at every switch between any tabs.

## v3.11.2 (Build 74)

**A server whose sign-in expires keeps you signed in.** An Audiobookshelf
server that signs in only with an access that expires after an hour, by
password or by single sign-on, no longer asks you to sign in again: the app
keeps the renewal token the server gives and renews the access when the
server refuses it. Servers that still give the long-lived token work as
before. Signing out removes the renewal token too.

**The renewal follows your consent for plain http.** The renewal token, and
an upload of an audiobook, go to a public server reached without
encryption only when you agreed to that address, as every other request
of the account does. A renewal token that cannot be read yet, before the
first unlock of the phone, is read again when the access needs it, instead
of counting as none. Signing out empties the renewal from memory too. A
server that gives an access that expires but no way to renew it now says
so: use an API key there.

**Switching tabs is calmer.** The lock on a paid podcast's tile is now
known before the tile is drawn, so a tab switch no longer reads the
keychain once for every tile with a lock. The symbol of the tab you switch
to no longer disappears for a moment.

**Three small fixes.** The foreign podcast import no longer locks its
buttons when it has nothing to apply. A short radio row keeps its seats for
stations beyond the country's best known ones. A page that loads something,
such as the groups of the library, the artist page or the lyrics, no longer
shows an older answer when a newer one arrived first.

**A damaged list in the settings is kept.** When a stored list, such as
blocked feeds, consents or recent searches, holds something the app cannot
read, the app now sets it aside before it writes the list again, instead of
replacing it with an empty one.

**Every song of an artist in CarPlay.** An artist in the car now opens a
page with all of their songs, one section per album in the order of the
artist's page in the app, and a tap plays the album from that song.
Before, an artist showed only their albums, and an album always started
from its first song. If some albums cannot be loaded, the last line of the
page says how many.

**Browse fits on one screen.** The page behind Browse shows each area as
one row with a tile per source, a mosaic of three covers from what the
source holds with its name below, instead of a row of titles for every
source. A tap opens the source as before. The public and independent
radio play feeds show the images of their shows in the mosaic.

**More radio stations show their logo.** A station the catalog lists
without a homepage now finds its logo through a related entry of the
same station whose website carries its stream, for example the bigFM
channels Oldschool Rap, US Rap & Hip-Hop and one entry of Niedersachsen.
A station of the same name from another broadcaster keeps its own
initials.

**Every download asks before it uses cellular data.** With Warn When
Not on Wi-Fi on, saving a book for offline from its menu, downloading an
album, a song or an episode, and taking a LibriVox title to your server
all ask first, as the book page did, with the same question.

**A failed next page says so.** In Music, when the next page of songs,
of a genre or of the Jamendo shelf does not load, a line under what is
already there says that no more could be loaded, instead of the list
simply ending. The old records load the shelves that are still missing
when you come back, and keep the ones that stood. A server that sends
the same albums again no longer fills the album grid with them.

**Renaming a playlist takes only a real name.** Rename stays off while
the field holds only spaces or a line break, and an album playlist shows
its new name at once.

**Clearer answers in a few places.** Siri says that a playlist is still
being read instead of saying it is not on this device. The gpodder
conflict page says why it could not load: no connection, a refused
sign in or a server error. A podcast search shows only the answer to
what stands in the field now. A podcast you delete on the server keeps
its page open if it had already gone before you confirmed.

## v3.11.1 (Build 73)

**Recently Played in Music shows your server again.** An album you heard
on the server or on another device stands by the time you heard it,
between the catalogue titles, instead of behind all of them where the
row cut it off. The server playlists you heard stand there too, by the
time you heard or shuffled them, as in Listen Again.

**A field of only spaces no longer offers to sign in.** On the
audiobook server, Mär Sync, gpodder, Radio, the login of a premium feed
and the Pocket Casts import, a button that needs an address, a user or
an email stays off while that field holds only spaces or a line break.
The audiobook server reads its address, user and token by the same rule
as the other pages, and the Pocket Casts import signs in without a
pasted line break.

## v3.11 (Build 72)

**Right after the device restarts, Mär no longer thinks your own playback runs on
another device.** Until the device is first unlocked, Mär cannot read
its own lasting id and now waits with its verdict instead of taking its
own last claim for another device's. Once the id is there it judges
again.

**A pasted server address with a line break is saved without it.** On
the gpodder, Jellyfin, Subsonic and podcast pages the address, user name
and Pinchflat token are saved as the page reads them, spaces and line
breaks aside, and so are an own radio station, a new link of a podcast
and the account of a Mär Sync sign in. Before, a
line break at the end stayed in the saved address, and the page did not
show it as a change.

**A new Subsonic API key signs in with what you typed**, like a new
password: the button reads Sign In, and leaving the page no longer saves
the key unchecked.

**A playlist's length reads as a time.** The pill under a playlist says
1:12:00 for an hour and twelve minutes, the form of every other time in
the app. Before it said 1:12, which read as one minute twelve.

**Every line that says Mär is at work looks the same**: a spinner and a
grey sentence, now also in the search, while more books load, while
local files are imported, while a catalog page loads its parts, while a
LibriVox book uploads and while a foreign import runs.

**Downloaded books open on their own page.** The Downloads heading in
Audiobooks leads to a page with all of them, as in Podcasts, instead of
a Show All button that unfolded the list in place.

**Adding a feed with a login says when the login could not be stored**
in the keychain, with its code, and does not add the feed without it.

**A LibriVox book no longer says the library could not be reached** on
a device without an audiobook server. It only asks a server you are
signed in to.

**A new password signs in with what you typed.** On the gpodder,
Jellyfin and Subsonic pages a changed password turns the button into
Sign In, which saves and checks what the form holds. Before, Test
connection still checked the old password, and leaving the page saved
the new one unchecked.

**The Playlists page in Music shows your Mär playlists too**, with
their Mär capsule, beside the server's lists, as the tile counts them.

**A failed OPML export says so**, with the code the system gave.
Before, nothing happened.

**A premium feed's sign-in that cannot be stored says so.** The sheet
stays open with the sentence and its code, so you can try again at
once. Before, it closed as if it had worked.

**Adding to a playlist always says when nothing went in.** Several
titles that are all in the list already, or only a radio stream, get
the sentence one title gets. A playlist another device deleted is named:
“Favourites” no longer exists.

**The music bar ends where the song ends**, also when its chapter says
it runs longer than the title.

**A bookmark between two chapters is named by its time**, as the player
names no chapter there.

**Drive mode and the shuffle icon speak to VoiceOver**: Play, Pause,
Skip back and Skip forward with the seconds of your setting, Close and
Shuffle.

**Lyrics that could not be fetched offline are fetched again** once the
network is back, not only after the app starts again.

**The play button on a station card is a button of its own.** VoiceOver
reaches it beside the card; it looks the same.

**The sync history names the server a position went to**: Jellyfin,
your Subsonic server or Audiobookshelf. Titles on this device reach no
server and get no line.

**Pulling to refresh in Music renews the covers of Recently Played**
too.

**A time looks the same everywhere.** The player, the mini player, the
sleep timer, bookmarks and chapters write a time as 5:03 below an hour
and 1:02:03 from an hour. Before, the player showed 05:03, bookmarks
0:05:03 and live radio 65:03 after an hour.

**Every catalog tile offers Play Next and Play Last.** A long press on a
title on the audiobooks page, in the row of a source and in the mixed
rows offers them too, as on the other catalog pages.

**My Stations orders itself at once.** Taking the star from a station
moves it to Most Played straight away, not only the next time the page
opens.

**The page of a text-only episode says Text only**, as its row does.

**The downloads on the Podcasts tab no longer expand in place.** Their
heading leads to the page with all of them.

**gpodder offers the way to the local network settings**, as Jellyfin
and Subsonic do, when iOS keeps Mär from a server at home. The line
that says Mär is working is grey everywhere.

**A LibriVox cover is read like a podcast cover.** A book no longer
takes the picture of one of its chapters, and addresses in single
quotes or with an escaped ampersand load.

**Switching genres on the audiobooks page no longer flashes an error.**

**A favourite or own station from another device that this version cannot read now stays instead of disappearing.**

**A recently heard station and the chosen stream of a station stay too.**
When another device said something about them that this version cannot
read, the station left „Listen Again“ and the stream choice was
cleared; now both stay as they are here.

**A known server, a podcast subscription and a hidden title stay too.**
When another device said something about them that this version cannot
read, the server was forgotten along with its headers, the podcast was
unsubscribed and the title came back to Continue Listening; now all
three stay as they are here.

**A playlist keeps what a newer version of Mär added to it.** When a
device with an older version wrote a playlist back through iCloud, a
field only the newer version knows was lost; now it travels on
unchanged.

**A playlist keeps its name when the new one is empty.** Renaming a
playlist on this device to a name of only spaces left it without a name;
now the old name stays.

**„The source did not answer.“ says the code everywhere.** The pages of
the free catalogs and of music, CarPlay and the radio tab now end the
sentence with the code the server or the system reported, in brackets,
like the other error messages. The radio line of a region stays without
one, because it stands for several lists at once.

**A playlist change or a favorite the server refused says the server's
code.** When renaming or deleting a playlist, removing a song from it or
setting a favorite did not go through, the message „The source did not
answer.“ now ends with the code the server or the system reported, in
brackets, like the other error messages.

**A library you switched to shows its own books after a restart.** When
you chose another library and Mär ended before it had loaded the new
one, the next start counted the books of the old library as the new
one's, and a new library that is really empty kept showing them. The
stored books now know their library.

**A Subsonic API key the keychain did not keep now says so.** The
Subsonic form says „The sign-in could not be stored in the keychain.“
with the keychain's code also when the API key was refused, not only the
password; before, a refused key was silent.

**A choice you removed stays removed after iCloud reads everything
again.** When iCloud could not take a change for a while and then had
to read all your settings from the start, Mär showed the old value of a
setting you had just changed, and a setting you had removed came back
and was never removed from iCloud. Now what this device still has to
send stays as you left it, for settings, playlists, listening positions
and statistics, and goes out once iCloud takes it. A newer listening
position from another device is no longer deleted by an older cleanup
on this device that was still waiting to be sent.

**Mär Sync stops saying its key was not stored once it is.** When the
keychain refused the key of the Mär Sync service and a later connection
stored it, the page kept saying „The key of this service could not be
stored in the keychain.“ as long as the requests after it failed for
another reason; it now shows what really fails.

**A crash while signing in to Mär Sync no longer mixes two sign-ins.**
Address, account and token are now stored together in one step, so
an app that quits in the middle of a sign-in never sends the new token
to the former address.

**A deleted playlist stays deleted when its marks do not read.** If
the stored marks of deleted playlists held an entry Mär could not read,
the next deletion used to throw every earlier mark away, and the lists
deleted before came back with the next sync. Now the marks that read
stay, and what does not read is kept as it was.

**Signing out of iCloud stops a sync that is still loading.** When you
sign out or switch the iCloud account while Mär is reading changes
from iCloud, it now stops after the page it is waiting for and does
not save how far it got; before, it read on to the end and saved it.

**The Subsonic password field opens the keyboard.** The Subsonic page
now asks whether you sign in with your password or an API key and shows
one field at a time; what you typed in the other stays. Before, the
password and the key stood one below the other, and tapping the password
showed the iOS panel offering a strong password instead of the keyboard;
its button would have written one generated value into both. With the
key chosen and no password typed, a line says that Mär needs the
password when the server offers no key. API keys and tokens (Subsonic,
Audiobookshelf, Pinchflat) are no longer marked as passwords, so
password managers no longer offer to save them; Mär keeps them itself.

**A typed server address is kept until you sign in.** On the Subsonic,
Jellyfin and gpodder pages, another address or user name you type stays
a draft: leaving the page saves none of it, a line under the address
says "Not saved yet.", and the draft is in the fields again when you
come back, also after a restart. The button then says "Sign In" and
switches to the new server; without a draft, "Test connection" only
checks the stored account and saves nothing. Sync Now and loading the
libraries use the stored account. Before, leaving the page with a half
typed address switched the server and forgot the sign-in and what the
old server had sent. A draft never holds a password.

**An empty answer from the server no longer wipes your books.** When
Audiobookshelf answers that a library holds no books while this device
held some, Mär now keeps the library and its start rows as they were
and removes nothing:
playback speed, where you stopped, positions not yet sent, the recent
jumps and offline bookmarks of each book stay. The same holds when the
device could not read its own copy yet. A library that really is empty
is cleared once a book comes again. An empty folder list from a Subsonic
server likewise keeps which folder is music and which is audiobooks.

**Shuffling a small Jamendo genre plays something.** The random start
stays within the tracks the genre holds once Jamendo has named their
number; before, a genre with fewer than 600 tracks often drew past its
end and played nothing.

**Music lists no longer stop early or repeat an album.** When the server
sends an album or song without an id on a page, the album grid and the
song list now load on to the end; before, they stopped at that page,
and the next page started one too early and showed an entry twice.

**Each letter once in the search index.** Titles beginning with Æ, Ø,
Ł or Œ now stand under A, O and L, and titles beginning with ß under S;
before, these letters split their base letter into two sections, and
the index named A, L and O twice.

**Reloading catalog data clears looked-up images too.** The feed images
and station logos the app looked up, and the title counts of the
popular catalog rows, are cleared with the rest and looked up again
when next needed.

**The popular rows of the free catalogs no longer stand empty.** Each
day they show another page of their most popular titles; when a
catalog has shrunk and that page lies past its end, the row now shows
the first page instead of nothing. The daily page is now worked out for
each language from the number of titles the catalog names for it, so a
language with few titles changes from day to day as well. The same now
holds for the classical, netlabel and record rows and for the previews
of the subject shelves, where a small shelf used to look past its end
almost every day.

**What you queued comes first in the car's Up Next.** When the car
allows fewer rows than are waiting, the titles you queued yourself fill
the list first and the rest of what you started follows; before, each
part could take the whole list.

**No chapters past the end of a book.** When a server reports a book's
length as zero, the length of its files counts instead, so a chapter
that starts after the book ends no longer shows in the chapter list.

**Jellyfin too: one broken item no longer hides the rest.** An item the
server sends without an id is left out and the album, playlist, search
or audiobook library shows the others; before, the whole list failed to
load. A library missing such items is not taken as complete, and an
audiobook missing one of its files is not opened at a shifted place.

**One broken song no longer hides a whole album.** When a Subsonic or
Navidrome server sends a song, album, artist or playlist without an id,
that one entry is left out and the rest shows; before, the whole album,
playlist or search failed to load. A playlist with such an entry no
longer removes songs by position, which could have removed a different
song on the server, and a library load missing such songs keeps the
songs already on the device.

**Covers no longer make scrolling stutter while they load.** A cover
fresh from the network is made into a picture in the background; before,
the first one took about 15 ms of the screen, and a cover that could not
be shrunk was decoded whole while it was drawn, up to a tenth of a
second.

**Your Audiobookshelf library stays chosen.** When the server lists its
libraries without the one you chose, for example while it is being
rebuilt, the settings show the library that is loaded but keep your
choice for when it is back; only picking another changes it. Adding a
private feed that fails no longer keeps the sign-in you typed: a
sign-in that was stored for the feed before comes back.

**Fewer repeated requests on a bad connection.** A request that times out
or loses its connection is tried three times, no longer up to nine,
when the library loads. Two tiles of the same radio station look up its
logo once, and a lookup shared by several tiles no longer waits for the
first tile's delay.

**All Books in the car no longer freezes on a large library.** The list is
sorted in the background; before, the car stood still for a moment while
every book was sorted. A list that arrives after you opened another
screen in the car no longer covers it.

**Where you listened on another device stays.** Switching accounts on a
device where a paused title had not reached the server yet could carry
that older position over the newer one from your other device. A
bookmark made offline goes only to the server you made it on, and a
private feed whose login cannot be read before the first unlock keeps
its label.

**What you deleted on one device stays deleted after a long pause.** A
playlist, a setting or a device's listening statistics removed on another
device while this one had not synced through iCloud for a long time no
longer comes back. Signing out or switching the iCloud account now also
ends a sync round that was already under way.

**"More from …" under a show names its genre in your language.** For
genres like Arts, Music or TV & Film the heading showed the directory's
lower-case English key. A category the feed names that is none of
Apple's topics stays as the feed wrote it.

**Plain http says so earlier and more clearly.** When you enter a public
server address without encryption for a source and leave the field,
Mär asks right there whether to sign in anyway, not only when you sign
in. A request held back for such an address now says why: the server is
reached without encryption, please confirm it in the settings.

**The API key of a music server says what it does.** Under the field
stands one line: signed in with the key and the password is not sent,
or this server offers no key sign-in and Mär uses the password. The
field explains which servers offer a key.

**Removing subscriptions asks in the middle of the screen.** Before a
gpodder conflict removes subscriptions from this device, the question
names how many and its red button says Remove.

**A Mär Sync address is just the service.** An address with a query or
a fragment after the host is refused like one with a path, with the
same sentence, so nothing after the host rides along on every request.
An address stored that way reads as signed out, and signing out works
there as before.

**CarPlay lays long pages sooner.** The pictures of a page load side by
side, at most eight at once, instead of one after another.

**An Overcast import keeps half-heard episodes half heard.** A progress
in the file that is no real number now reads as not started, instead of
marking the episode as played.

**A feed address with a port works without its scheme.** Typing
`nas.local:13378/feed` subscribes like the same address without the port.
A home server you use over http keeps http.

**One odd entry no longer empties a free catalog row.** A list from
archive.org that mixes text and numbers, or carries a decimal, reads as
text instead of failing the whole answer.

**A station gets a logo only when the match names a station.** A longer
name like a festival that contains a short station name, or a bare
"Radio", no longer lends its logo.

**Pulling to refresh the free catalogs heals them again.** After a few
interrupted loads the catalog rows stopped trying by themselves for the
rest of the session; an explicit refresh now starts that count anew.

**Artist portraits whose file name holds a question mark load.** The
question mark stays part of the name instead of cutting it off.

**Small fixes.** Listening statistics save on time after the clock was set
back. A broken stored position no longer skews the show recommendations.
A search source that fails is logged with its reason, apart from one that
ran out of time.

**A long show starts with its first episodes.** The page of a show with
many episodes shows the first ten in its order (twenty on a wide screen) and below
them "Show All" with the count, so the similar shows under the list are
in reach. The episode that is playing always stays in the list. A show
with up to twelve episodes (twenty-two on a wide screen) shows all of
them, as before.

**Your server headers reach your other devices through Mär Sync.**
Headers you entered for a server now travel sealed with the sign-ins of
your private feeds, so Mär on Android and the desktop gets them too, not
only your Apple devices through iCloud. Removing them travels the same
way. They go only with the Mär Sync account they were set under.
Signing out of Mär Sync at an address saved with a path, from before
such addresses were refused, now also removes the key of your private
feeds from this device. On Android and the desktop this follows later.

**Small things that held on too long.** With RSS switched off, its shows
no longer appear on Start, in the car or in the search of your device;
your subscriptions stay. The widget no longer shows a title as playing
after the system ended the app. Skipping back at the start and forward
at once now lands where you expect. A bookmark the server refused and
that still waits shows once. The car shows the stations of the account
you switched to at once. Before your library is first loaded, the
search of your device keeps what it had. A track kept from a server
whose address changed to plain http over the internet plays only once
you agree to that address. On Android and the desktop the RSS switch
and the plain http streams follow later.

**An API key of its own for a Subsonic server.** The form has an
optional API key field. Fill it with a key from your server's settings,
and where the server offers it over https, Mär signs in with the key
alone and never sends your password. It replaces the switch that used
the password field as the key; a key kept there moves to the new field
by itself.

**Plain http over the internet is said out loud.** When a server is
reached over http at a public address, its form says the connection is
not encrypted, and signing in asks first. Until you agree, Mär sends
nothing to that address, not even in the background; the answer is kept
for that exact address and forgotten when you sign out. A source already
set up that way before this update keeps working. Addresses at home, in a
Tailscale network or behind names like `nas`, `.lan` or `fritz.box` stay
quiet, as does Mär Sync, whose own encryption covers it either way.
Headers you entered for such a server travel there only once you agree,
also with downloads and streams. On Android and the desktop this follows
later.

**Mär Sync is ready for quantum computers.** On iOS 26 and newer, the
encrypted session with your Mär Sync service adds a post-quantum key
exchange (ML-KEM-768) to the one it had, so a recording of today's
traffic stays closed as long as either holds. A service without it is
reached as before.

**Fewer surprises when things change.** A new feed link for a show
that turns out to be another show you already follow now merges the two:
your listening positions move to it, and Mär says so. Resolving a
gpodder conflict asks before it removes subscriptions from this device,
with their number, and looks at the current state first. When a new
playlist is created but the title cannot be added, the sheet closes and
says the playlist stands without it. A bookmark the server refuses for
good now also appears under Notices. Episodes of private feeds no longer
carry their cover to your other devices in a playlist. The Notices list
keeps its lines when one of them comes from a newer version of Mär.

**CarPlay shows what is there.** A list or routine starts as it is now,
not as it was when the car last built its tabs. A new radio favourite
appears in the car at once. After a restart, the Audiobooks tab stays
until the iPhone is unlocked, and the car fills in once it is. Empty
pages and tabs say so instead of staying blank. The radio tab keeps
within what CarPlay allows on one list. When a source does not answer,
the car says so again instead of showing an empty list. Playing and
pausing no longer make the car ask your music server again; it asks when
the source or the playing title changes. Pictures in the car's lists come
in the size CarPlay asks for.

**Single sign-on returns to Mär's own address.** Signing in to an
Audiobookshelf server with single sign-on now comes back to
`maer://oauth` instead of the address of Audiobookshelf's own app. If
your server uses single sign-on, its administrator adds `maer://oauth`
to the allowed redirect URIs in the server's OpenID settings; until
then, Mär says so when the sign-in is refused.

**Requests from outside do what was asked last.** Asking Siri or the
quick action to continue after naming a book now continues the book you
heard last. Tapping a new episode's message while the app was closed
opens the show. After swiping the app away, the Continue Listening
widget stops where playback stopped instead of running on for an hour.
After signing out or switching servers, the lock screen names the
playing title anew. Siri and the iPhone's search answer faster with a
large library.

**A failed reading no longer empties what it could not read.** Your
books and shows stay in the iPhone's search when the library cannot be
read or the server's shows are still loading. The Continue Listening
widget keeps its titles when its file cannot be read, and while the
device has not been unlocked since it started. Running background
downloads keep their targets when the app starts.

**Pages show what is true.** The default speed shows its step again after
1.1 or 0.8. The artists tile in search keeps the list it opened. The
bookmarks of a book no longer call a server error "offline", and a
deleted bookmark does not come back. When your server's libraries cannot
be listed, the free catalog says so and offers a retry instead of hiding
the option. The Continue Listening quick action and widget no longer lose
their title while the library is still loading. Before the first unlock,
a refused show and the Audiobookshelf page say that the sign-in is read
after unlocking, instead of asking for a new one or showing a placeholder
address. Stream and feed addresses are shown without passwords or tokens
everywhere. A transcript larger than ten megabytes is no longer
downloaded at all.

**Settings pages keep what you did not change.** Moving a switch while an
address was half typed on the music server page could make Mär forget
the password and the library of that server; addresses are now saved
when you test, sync or leave the page. A switch you did not touch is
left as your other device set it. Disconnecting gpodder turns it off.
Pinchflat checks the server before it saves the address. The key of the
sync service is kept for the address that was asked. A podcast with a
login stays on your device instead of going to Audiobookshelf without it.
Adding to a playlist keeps the server you picked and says when titles
could not be added. Deleting a bookmark removes the one you swiped.
Radio rows of an earlier country choice no longer arrive late, and
automatic downloads no longer run twice at once or forget their episodes
before the downloads on the device were read.

**Radio logos stay put.** A station logo was sometimes looked up again,
and replaced, just because you scrolled past its tile quickly. Only a
logo that really fails to load counts now. Stations whose home page is
not in unicode text find their icon too.

**Albums across several music folders page correctly.** With a Subsonic
or Navidrome server that feeds the music tab from more than one folder,
a page of albums held too many entries, out of order, and paging skipped
some. Each page is now one page of all folders together, in order.

**The nightly podcast refresh keeps going.** When a background refresh
was ended before it finished, no next one was planned until you opened
the app. The next refresh is now planned first.

**No crash from a number that cannot be counted.** Mär no longer closes
when an import, a podcast, a server or the listening totals in iCloud
send a length, a position or a count that is endless, undefined or too
large.

**Moving to the free version of a show keeps what you heard.** When you
switch a paid show to its free version or give it a new link, what you
have heard goes with it, never to another show that was added at the
same moment.

**What waits during an account switch is kept.** Listening history,
played episodes and playback notices that came in while a switch of
account could not finish yet were lost when the app was closed. They
now wait on the device and land with their account at the next start.
Listening totals, positions and subscriptions that could not be written
at once are written with the next save instead of being dropped.

**Audiobooks from the free catalogs count for the rating request.** An
audiobook from LibriVox, Project Gutenberg or the Internet Archive heard
to its end can now lead to the occasional request to rate Mär, like a
book from your server or a podcast episode. Music from the catalogs does
not.

**Private feeds can go to Audiobookshelf if you want.** The button that
puts your subscriptions on Audiobookshelf left private and premium feeds
out without saying so. It now says how many it left out, and a new
switch, off by default and set per server, also transfers the feeds
whose key is in their address. The page says that the key is then on
the server for every user of the library to see. Feeds that need a
username and password stay on your device, because Audiobookshelf
cannot sign in to them.

**A bookmark the server refused can be seen and deleted.** A bookmark
made on this device that your server refuses for good now stands in the
book's list like any other, and you can delete it there. It was kept on
the device but shown nowhere, and in rare cases it could be lost.

**Hints in orange are easier to read in light mode.** The orange hint
lines, the notes in the sync history and the notes beside a row and an
import result used the system orange, which is hard to read on white.
In light mode they now use a darker orange with the contrast text needs;
in dark mode they stay as they were.

**Bookmarks waiting to be sent survive an entry Mär cannot read.** When
one entry of the bookmark queue could not be read, for example after
going back to an older version of the app, the whole queue was set aside
and none of its bookmarks was sent. Now every bookmark Mär can read is
sent, the unreadable entries stay on your device and are tried again
later, and the sync history says so.

**New episodes are announced even with an older date.** A new episode
whose date lay before the newest one you had seen never got a
notification. Mär now remembers which episodes a show carried, so every
episode that was not there before counts as new.

**A Mär Sync address takes no path.** An address like
`https://example.com/sync` was taken, and behind a proxy the sign-in
failed later. The service page now says at once to enter the address of
the service without a path.

**Your device stays one device for gpodder and Jellyfin.** When the
app started before the device was unlocked, it could give itself a new
name, and the server listed the same iPhone twice. The name is now kept
a second time on the device and is never made new while it cannot be
read. Which account owns what you heard is kept the same way.

**Lists keep what they hold when part of them cannot be read.** Your
most played radio stations are no longer cut down to one when their play
counts cannot be read. A song list that missed a song while adding new
ones is loaded in full the next time, instead of counting as complete
for a week. An episode without an audio address no longer takes the
listening state of another app that has none either. A recent search
that began like a name of the app's test data is no longer removed on
all your devices.

**Small things that showed or did the wrong thing.** A podcast that
blocks only one directory is no longer treated as private. A recording
without a real year no longer counts as free of rights. A song saved as
MP3 is no longer taken for a converted file when the server names the
type differently. With LibriVox switched off, the app no longer loads
its catalogue at start. A chapter without an end is left out. Lyrics,
server extensions and error messages from a Subsonic server still load
when one entry has an unexpected form. The listening history shows the
authors of Project Gutenberg books by name after every start.

**Wikimedia off means off for artist pictures too.** With Wikidata and
Wikimedia Commons turned off under network services, artist pictures
still asked Wikidata. They now look nowhere while the source is off.

**Bookmarks made offline no longer wait behind one that is gone.** When
you deleted a bookmark offline that was already gone on the server, Mär
kept trying to delete it, and every later bookmark of that book waited
behind it. Such a delete now counts as done. A bookmark the server
refuses for good stays on your device, is not sent again, and the sync
history says so; the later bookmarks of the book go out.

**A new Pinchflat password reaches every channel.** After you changed the
password of your Pinchflat server, only channels mirrored from then on
used it, and the ones mirrored before stopped loading. Now every channel
of the server takes the new password at the next mirror.

**A Pocket Casts import finishes when one show does not answer.** If
Pocket Casts could not give the listening state of a single show, the
whole import stopped. Now that show comes without its states, and every
other show brings its own.

**One is one.** Counts said "1 books", "1 channels" or "refused 1 times";
seven sentences now have a form for one and a form for many, in every
language of the app.

**The count on show tiles follows you.** Your choice of the number on
podcast tiles now travels to your other devices, like the sort and the
filter of the podcast view.

**A hidden channel stays hidden.** When you hid the only channel mirrored
from a Pinchflat server, it came back after Mär restarted. It now stays
gone.

**Mär asks for a rating, at most once a year.** After you hear a book or a
podcast episode to its end, Mär may ask you to rate it in the App Store.
It asks later, when you are back on Home or in the library, never in the
player or in the car, only after you have listened on at least 7 of the
last 30 days, and never again for a year. Whether the request appears is
up to iOS, and you can turn such requests off in the App Store settings.

**Smoother scrolling while a catalogue downloads.** While a free
catalogue was being downloaded, Mär saved the whole catalogue in the
foreground after every part, and scrolling could stutter. It now saves
in the background.

**The library appears faster with several sources.** Mär asked its further
book sources one after the other, so one that could not be reached held
up the whole library. They are now asked at the same time.

**No more cellular question for the daily catalogue update.** On mobile
data the daily top-up of a catalogue you already have asked as if it
were the whole download. It now waits for Wi-Fi and the catalogue stays
usable.

**A catalogue you switch off leaves Home at once.** After switching off a
free catalogue such as LibriVox, its row stayed on Home until the next
start. It now goes with the next refresh.

**In the car, a show you have not followed keeps its own order.** The
episode list of a show you only listened to in the car used the sort of
followed shows. It now uses the sort you set on that show's page.

**A server address in capitals signs in.** An address typed as
„HTTPS://…“ got a second scheme in front of it and could not be reached.
The scheme is now recognised in any case.

**Searching the Internet Archive finds titles with colons and brackets.**
A colon, a bracket or a quote in the search text changed the search
instead of being searched for. Such characters are now searched as typed.

**A pause during a call stays a pause.** When you paused during a call or
an alarm, playback started again when it ended. It now stays paused.

**The sleep timer no longer leaves the sound quiet.** With the timer set
to the end of a chapter or track, jumping back during the fade left the
volume low. It now comes back to full. The timer also offers the minutes
you chose last again, not the rest it carried to the next title or the
sum of an extension.

**The widget follows a stop and a change of title.** After stopping,
the Continue Listening widget could keep showing the title as playing,
and after switching titles quickly it could show the cover of the one
before. Both now follow what is loaded.

**No more "adopted server position" when nothing was adopted.** When a
title started where this device had last saved it, the player still
said it had taken the position from the server. It no longer does.

**Cancelling a large jump asks once.** When you cancelled a large jump
from the lock screen, the jump back asked the same question again. It
now goes back without asking.

**A radio station keeps its logo after a reconnect.** When a station's
stream stalled and Mär reconnected, the lock screen and the widget lost
the station's logo. It now stays.

**Listening time counts real time at every speed.** At 2× the statistics
counted each minute of listening as two. They now count the time you
actually listened.

**Continue and Recently Added keep their order.** Two titles with the same
time could swap places each time the library was rebuilt. Their order is
now fixed.

**LibriVox covers come back after a network hiccup.** When the large cover
of a LibriVox book could not be loaded once, the book kept the small
picture until Mär was restarted. It is now loaded again next time.

**Recent searches keep only what you searched for.** A pause while typing
left half words like „Hörb“ in the list. Now only a search you send or
whose result you open is kept.

**The player no longer says "synced" too early.** When a title started
and its waiting position could not be sent, the player still showed it as
saved. It now shows that the position is waiting.

**The first sign-in keeps the widgets.** Signing in to Audiobookshelf for
the first time counted as a change of server and emptied the widgets. It
no longer does.

**A fresh sign-in is not asked for again.** When you signed in again while
Mär was still checking an expired session, the check could ask you to sign
in once more. It no longer does.

**Going back to the previous song keeps it when it cannot open.** When
the earlier song failed to open, it disappeared from the way back and
the song you were on moved in your queue. Both now stay as they were.

**Playing on skips a title that cannot start.** When the next title in a
list could not be opened, playback could stop there instead of moving on
to the one after it. It now moves on.

**Searching on the device finds your current books.** The books Mär offers
to the system search were only updated when the library was loaded from
scratch, not on an ordinary start. They are now updated on every start.

**Sorting by series in descending order keeps the volumes in order.**
Descending used to turn the whole list around: the volumes of a series ran
from last to first and books without a series moved to the top. Now only
the series change their order.

**Switching libraries shows the new one.** A refresh of the library you
just left could finish after the switch and show its books in the new
library. It is now dropped.

**Your books stay when the sign-in cannot be read yet.** Right after a
restart, before the first unlock, Mär could not read its sign-in and
showed an empty library. It now shows the books it knew.

**A jump no longer snaps back for a moment.** Right after a jump the
position could briefly show the place from before. It now stays where
you jumped.

**Fast taps on skip add up.** Two quick taps on skip forward moved only
once. Each tap now counts.

**A repeated hint stays as long as the first.** When the player showed the
same hint twice in a row, the second one could vanish almost at once. It
now stays its full time.

**The number on podcast tiles is easier to read.** The number
now stands in white on a darker red, in light and dark mode,
so it reaches the contrast small text needs.

**A device with a wrong clock no longer pauses your other devices.** When
one device's clock ran ahead, its playback looked newer than any start on
another device, so every play there paused again at once. Playback from a
clock more than a minute and a half ahead is now ignored.

**A forgotten listening position leaves iCloud too.** When Mär removed a
position, the removal never reached iCloud, and the old position stayed
there. It now does.

**Sync starts again after you delete Mär's iCloud data.** When the app's
data was deleted in the iCloud settings, Mär kept trying to write to what
was gone and never synced through iCloud again. It now sets up its iCloud
storage anew and sends what is waiting.

**Your podcasts on this device stay off Audiobookshelf unless you ask.**
Mär used to copy every podcast you follow on this device to your
Audiobookshelf server at each start, private feeds included, and set each
to download there by itself. Now this happens only when you tap Sync
subscriptions to server, never for a feed with a login or a premium
feed, and the server downloads nothing on its own.

**A podcast you unfollow right after opening Mär stays unfollowed.** In
the first moment after the start, while Mär was still loading the
episodes, an unfollowed podcast came back once loading finished. It now
stays gone.

**The library keeps the sort direction you chose on another device.**
When you changed both the sort and its direction on one device, the
other device took the sort but put the direction back to its default.
It now takes both.

**Your place is saved when playback stops on its own.** When the system
stopped the audio or a file failed to load, the place where it stopped
was not sent to the server, and other devices kept an older one. It is
now saved like a pause.

**gpodder can be disconnected while signed in.** The gpodder settings now
end with a Disconnect gpodder button whenever this device is signed in.
Before, it only appeared while gpodder was paused after an account switch.
It asks first, at the button, signs this device out and changes nothing on
the server. The question to continue with this account after an account
switch now opens at its button too.

**Adding a feed with empty login fields keeps its saved login.** Tapping
Add Feed without a user name or password used to delete a login already
saved for that feed. Now nothing is saved in that case.

**Mär Sync no longer overwrites newer playlists or choices.** When the
answer to a save was lost on a bad connection and another device saved
in the meantime, the next sync could put the older state back. Mär now
merges again before it saves.

**A title with an impossible length no longer hangs Mär.** When a server
reports a length that is not a real number, the player shows only the
real chapters. Very long titles keep their jump marks, spaced wider.

**Reordering a playlist that just changed no longer closes Mär.** When a
playlist was updated from another device while you were moving its
entries, the move could point past the end of the list. Such a move is
now left out, and the list stays as it is.

**A broken statistics entry from another device no longer closes Mär.**
Listening time that another device reports is now held to what a day
can hold before it is added, so one impossible number cannot stop the
app on every device.

**An AntennaPod file with a broken number no longer closes Mär.** A
position or length in the file that is not a real number is now read as
missing, and the rest of the file is imported as usual.

**An import that subscribes nothing says why.** When a podcast file names
shows but follows none of them, the import no longer just shows 0: it
says that none is followed there, and that listening progress is applied
once you follow a show.

**One podcast server across your devices.** When one device turns on
gpodder and another the podcasts of Audiobookshelf, the sync now keeps
the one switched on last on every device, instead of leaving both on and
writing your progress twice.

**Listening positions survive a storage hiccup.** When Mär cannot read its
store of listening positions at start, what you listen to meanwhile no
longer overwrites positions saved before; it is applied on top of them as
soon as the store reads again.

**Two private shows from one provider stay two.** Two subscriptions whose
private links differ only in their secret part are no longer folded into
one at start when they are different shows; only a renewed link of the
same show is.

**CarPlay lists come up sooner.** CarPlay now loads the covers of a row,
a playlist's picture and the shows' pictures together instead of one
after another.

**Play counts on Subsonic count each song once.** Opening Start while a
song plays no longer adds another play of that song on your Subsonic or
Navidrome server.

**A collection that does not start leaves what plays alone.** When you
start an album, a playlist or a folder and its first title cannot open,
the title that was playing keeps going on as before instead of continuing
into the collection afterwards.

**The lock screen keeps what plays after quick taps.** Tapping one title
after another in quick succession no longer leaves the lock screen and
the car empty while the last title plays.

**No endless loading after a quick second tap.** When you tap a second
title while the first one still loads, and the second cannot play
offline, the player no longer keeps showing that it loads.

**Playlists save with a broken duration.** A title whose source reports
no usable length no longer stops your playlists from being saved; the
entry is kept without a length.

**The bar stays readable over light covers in the dark.** In the dark
appearance the tab bar, the mini player and the search button lay a dark
layer under their words, so the tabs and the title of what plays stay
readable when a light cover lies behind the glass.

**Each tab in its own colour.** Audiobooks, Podcasts, Music and Radio
carry their colour on buttons, switches, progress and the chosen tab:
orange, violet, red and cyan, in the light appearance darker tones that
read on white. Start, search and settings stay neutral. The mini player
and its ring take the colour of what plays, the large player stays white.
The word of the chosen tab reads clearly on its tinted pill.

**The large card names the chapter you hear.** The Keep Listening card of
an audiobook now names the same chapter as the player and the mini player,
also while the book plays and right after you switch to another book.
Before, it could stand two chapters behind, and on a book whose chapters
do not cover the whole length it counted differently.

**The marks on a large card keep the same distance as its buttons.** On
the large cards of Keep Listening the marks at the top right, such as the
downloaded mark or the kind, now stand as far from the corner as the
Details pill and the download ring at the bottom. Before, they sat close
to the edge.

**Add to Folder from a show's menu.** A long press on a followed show in
the Podcasts tab offers „Add to Folder“, as the show's own page does, and
opens the same sheet. Shows of the Audiobookshelf server do not offer it,
there or on their page.

**A Subsonic server at its own port keeps its settings.** A server reached
at a port that is not the default, such as Navidrome at :4533, keeps its
chosen sign in, its type and its version after the update that put the
port into the server's key. Before, it started as if it were new: a key
sign in fell back to the token until it was chosen again.

**The station name instead of itself as a song.** When a radio station
sends its own name as the song title, the player, the lock screen and the
car show the station name as when no song is playing, not the name twice,
and the song before does not stay. A song or a show that only mentions
the station stays as it is.

**A server address without https:// in front works.** Subsonic, Jellyfin,
gpodder and Pinchflat read an address typed as „music.example.org/sub“ as
https://music.example.org/sub. Before, Subsonic built no connection and
its test said „Enter the server address.“ although an address stood in
the field, Jellyfin asked an address without a server, and gpodder did
not sync. An address with http:// or https:// is read as before. An
address that names no server at all now says „This address cannot be
read. Enter it like https://music.example.org.“

**Keep Listening at once without a server.** A free audiobook you start
on a device without a server stands in Keep Listening right away, not
only after the next start of the app. An episode you began of a show you
do not follow, and a radio play from a feed of the catalogs, stand in
Keep Listening too, on Start, in the widget and in the car. A title you
marked as heard leaves Keep Listening also when Mär never learned its
length. The page of a free audiobook counts its chapters, not episodes.

**The question about a lower position says what each answer does.** When
this device stands behind the position saved on the server, the full
player asks "You were further along", names the saved position and where
this device stands, and offers "Continue at <saved>", the filled button,
or "Set back to <current>". The question belongs to its title and goes
away with another one. Its notice above the mini player says "You were
further along" too, and tapping it opens the player with the question;
VoiceOver says so. While the question stands, the log holds one line for
it, not one every half minute.

**Switching devices no longer writes the old place over the newer one.**
When a book waited in the mini player on one device while you listened
on another, pressing play there could start at the old place, and if the
server did not answer in time, that old place was sent to Audiobookshelf
over the newer one. Now every start asks the server first: until it
answers, the device keeps what it plays only in its queue, asks again
while it plays, and moves to the newer place once the answer comes. What
you hear offline is sent when the server answers, unless another device
is already further. A book you hear to its end before the server answers
is sent as finished too, not only its last place.

**A server address typed with a name and password no longer lands in the
log when a request fails.** Three log lines (the progress sent to
Audiobookshelf, the LibriVox upload and one Jellyfin write) now name the
kind of failure instead of its full description, which contained the
address. A failed stream logs the code of the failure, not the player's
comment, which could hold a stream address with its key.

**An oversized number from a server no longer stops the app.** A book
whose year came as a number larger than the device can count stopped
Mär on every load of the library; the year now stays empty and the book
loads. The same holds for a song length in the lyrics lookup, the time
in the player and a runtime from the free catalog, and now for every
other number from a server, a file or another device that the app makes
whole: chapter lengths, bookmark times, sleep timers, positions sent to
gpodder, Jellyfin and Subsonic, and the skip interval that syncs between
devices. Each place shows its fallback or sends nothing instead.

**A private feed's address no longer reaches Siri, Shortcuts or
Spotlight.** An episode without its own id in the feed is named by its
audio address inside Mär, and in a private feed that address often
carries a token; such an episode now goes to Siri and Shortcuts under a
hashed id instead. A show whose feed has no title goes out under its
host name instead of its whole address. Shortcuts made before keep
finding their episode.

**A Subsonic server that signs in with an API key asks first.** When a
server such as Nextcloud Music refuses the usual sign-in and offers its
API key, Mär no longer sends what is in the password field as that key
on its own. The form says „This server signs in with an API key from its
settings, not with the account password.“ and shows the switch „Sign in
with an API key“; only after the switch does the key travel. The choice
is kept per server, and a port other than the default now makes another
server, so two services on one host no longer share it. A choice made
before stays at the default port. Over an http address the switch does
not show, since the key never travels there; the form says the server
needs its https address instead. Saving the same server with http
forgets the key choice made under https, also when the address was
saved without https:// in front.

**A stored sign-in no longer travels in clear text when an address goes
from https to http.** Saving the same Jellyfin, Subsonic or gpodder
server with an http address now removes what it handed out under https:
the Jellyfin token and user id and the stored password of all three. The
form says „This address is not encrypted, so the stored sign-in was
removed. Enter the password again to sign in over it.“ The library and
the subscriptions stay, it is the same server. Going from http to https
keeps everything. A port is a default only for its own scheme now, so
https on port 80 counts as another server.

**A service key the keychain did not keep is no longer taken as held.**
When the keychain could not store the key of a Mär Sync service at the
first meeting, the sign-in now stops before the password is sent and
says „The key of this service could not be stored in the keychain. Your
password was not sent.“ The sync opens no connection then, and its
status line says „The key of this service could not be stored in the
keychain.“ with the code until a connection holds the key; the rounds go
on trying. Accepting a new key says the same instead of „The new key is
held.“ and keeps the question open. Before, the key counted as held,
every later connection counted as a first meeting, and a different key
would not have been noticed.

**A sign-in to Mär Sync the keychain did not keep leaves the former one
standing.** When the keychain could not store the token of a new sign-in
to Mär Sync, the address, the account and the former sign-in now stay as
they were. Before, the new address was set without a token, and the
feeds and the sync followed it. Sync Now in gpodder and the PodcastIndex
secret now say „The sign-in could not be stored in the keychain.“ too,
and an older PodcastIndex secret is no longer lost when the keychain
refuses it.

**A paused download started again offline is fetched later.** When
you start a download you had paused while the device is offline, the
download now fails with its sentence and the pause ends. The automatic
download fetches the episode later. Before, the pause stayed, and the
automatic download left the episode alone for good.

**A sign-in the keychain did not keep now says so.** When the keychain
of the device could not store a password or token, the sign-in form of
gpodder, Subsonic, Jellyfin, Mär Sync and Pinchflat now says „The
sign-in could not be stored in the keychain.“ with the keychain's code,
as Audiobookshelf already did. Before, gpodder and Subsonic looked as if
they had never been set up, Mär Sync said „Signed in.“ and then stopped,
and Pinchflat blamed the server.

**A catalog says when it was last updated.** When a free catalog could
not be updated for longer than usual, its page now says „Last updated
on …“ under the collection. Before, an old collection looked like a
fresh one.

**A broken speed no longer stops playback.** A playback speed outside
0.8× to 2.0×, as it could arrive from another device, now plays at the
nearest speed Mär offers, and a speed of 0 or below at 1.0×. Before, a
speed of 0 could stop playback while Mär showed it as playing. The speed
of a show now offers 1.25× like the player instead of 1.2×; a show set
to 1.2× keeps it.

**Albums can be removed from Listen Again.** Long-press an album in
Listen Again on Start or its page and choose „Remove from Listen
Again“. It stays away until you listen to it again here, or on another
device where your music server reports that listen.

**An old Mär Sync service is named as such.** Signing in to a Mär Sync
service of an older version now says that the service is older than this
Mär and should be updated, instead of „The service answered with an
error. (401)“. A login in front of the service still shows the status.

**A paused download stays paused.** When you pause a podcast episode
that automatic downloads began, the next automatic run over Wi-Fi no
longer continues it, also after Mär restarts. It stays paused until you
resume, start, cancel or delete it, or it finishes; automatic cleanup
works as before.

**Mär Sync says when the service keeps failing.** When the Mär Sync
service answers a part of the sync with the same error three times in a
row, the Mär Sync page now says „The service has not answered properly
since …“ with the time and the status, and the source overview loses its
tick. Syncing keeps trying and the message goes away with the first
answer. Before, the page said sync was in use while nothing arrived.

**A download the server refuses names the status.** When a server
answers a download or its details with an error status, the download
now says
„Download failed. (404)“ with the status of the server. Before, the
status was lost and it said „Download failed: Something went wrong.
Please try again. (-1011)“.

**A wrong Mär Sync address says so.** When you test the connection to
an address where no Mär Sync service runs, such as a web page, or sign
in there, the Mär Sync page now says „No Mär Sync service answers at
this address. (404)“, so you know to check the address. Before, the test
said „The service answered with an error. (404)“ and the sign-in said
the service was older than this Mär and should be updated. Every other
status keeps its sentence.

**A refused Mär Sync write is said in your language.** When the Mär
Sync service refuses a write, the Mär Sync page now says only when it
happened, „The service refused a write on …“, and the line below says
what follows. Before, the raw English reason of the service stood
behind it in every language.

**A damaged Mär Sync key says what comes next.** When the key of your
Mär Sync service stored on this device is damaged, the Mär Sync page
now says „The stored key is damaged. At the next sign-in you confirm
the key of this service again.“ Before, it said the key could not be
read right now, as if reading again would help.

**Mär Sync says when it waits for an update.** When another of your
devices already syncs with a newer version of Mär, this device stops
writing that part until you update it too. The Mär Sync page now says
„Nothing was lost. This device syncs again once Mär is updated.“
instead of promising to try again at the next occasion.

**A sign-in the keychain could not keep says so.** When the keychain
does not take your Audiobookshelf sign-in, Mär says „The sign-in could
not be stored in the keychain.“ with the code of the keychain. If the
sign-in still works, it holds only until you quit the app, and the card
at the top of your library now says so until a later sign-in is stored;
before, nothing said it, and the app simply asked again after a restart.

## v3.10 (Build 71)

**Music servers wait for the unlock instead of signing in blind.**
Right after your iPhone restarts, before you unlock it the first time,
the app cannot read the stored password of Subsonic or Jellyfin yet. It
used to ask the server with an empty password then, or sign in again
with whatever it could read. Now the music source waits, the source
overview says the sign-in can be read once the device is unlocked, as
it already did for Audiobookshelf, and the music comes back by itself
when you return to the app after unlocking.

**The access to a private feed stays hidden in diagnostics.** The
password of a private podcast feed, as Mär Sync carries it between your
devices, no longer shows its value when a diagnostic, a debugger or a
crash report describes it. It leaves only sealed for your devices and
into the keychain. Nothing changes in how you add a private feed.

**The PodcastIndex secret stays hidden in diagnostics.** The secret of
your PodcastIndex access, and the one built into the app, no longer
shows its value when a diagnostic, a debugger or a crash report
describes it. It only ever leaves the app as part of a signature.
Nothing changes in how you search.

**The Audiobookshelf token stays hidden in diagnostics.** The token of
your Audiobookshelf sign-in, by password, by API key or by single
sign-on, no longer shows its value when a diagnostic, a debugger or a
crash report describes it, until it signs a request or is stored on the
device. Nothing changes in how you sign in.

**Failures no longer write private addresses into the system log.** When
loading an album page, a transcript, an episode, a cover or a download
failed, the app described the failure in the device's log with the
address it tried, and the address of a music server or a private feed
can carry its access code. Now such a line names only the kind of
failure. Radio streams you added yourself appear there with their
private part hidden.

**Music server passwords stay hidden in diagnostics.** Like the other
passwords before them, the password or key of your Subsonic server, and
the password, access token and Quick Connect code behind your Jellyfin
sign-in, no longer show their value when a diagnostic, a debugger or a
crash report describes them, until they sign a request. Nothing changes
in how you sign in.

**A catalogue that fails to update waits before it tries again.** When
the daily update of a free catalogue failed while the app already held
it, the app asked the source again at every start and every opened page.
Now it waits 15 minutes, then an hour, then six hours, also across a
restart, and asks again as soon as an update succeeds.

## v3.10 (Build 70)

**Passwords and tokens stay hidden in diagnostics.** A password or
token the app reads from the keychain no longer shows its value when a
diagnostic, a debugger or a crash report describes it; it shows dots
instead. The same now holds for the Mär Sync sign-in: its token and the
proofs of a password stay hidden until they are sent. The gpodder
password, too, stays hidden until it signs a request. Nothing changes
in how you sign in.

**The gpodder conflict page no longer shows a private feed's access.**
When a feed on the page had no show title, the page showed its host and
path, and a private feed's access code in the path stood on the screen.
Now it shows the address the way the other pages do, with the private
part hidden.

**An old subscription export no longer stays on the device.** An OPML
export made by an older version could stay in the app's temporary
folder when its share never closed, and it may carry private feed
addresses. The app now removes it at every start.

**An access code after the hash sign keeps a feed private.** A feed
address that carried its access code after a `#` was treated as open.
It now stays out of exports and directory requests like any other
private feed, and the shared link page treats it the same way.

**Private feed addresses are hidden everywhere the app shows them.** The
podcast settings, the list of feeds not followed, the premium feeds
section and the app's logs hid only some kinds of access codes in a feed
address; a code inside the address path stayed readable. Now every one
of them shows only the server of such an address.

**The sync history no longer keeps private feed addresses.** When gpodder
removed a show, the sync history kept a line for it with its address.
For a show without a title it kept the whole address, and an access code
inside an address path stayed readable on every line. Now such an
address shows only its server, and a history written before is read and
stored the same way.

**A podcast without a title no longer puts its feed address in the log.**
When your gpodder server removed a show that has no title, the app wrote
the show's whole feed address into the system log, including the access
link of a private feed. Now it writes only the show's own title next to
a masked address.

**A shared subscription list no longer stays on the device.** When you
share your podcast subscriptions as OPML, the file can include the
access links of private feeds. It stayed in the app's temporary folder
after sharing. Now it is deleted when the share closes, and at the next
start if the app ended before.

**More links open only as web addresses.** A radio station's website,
the source page of a title from Jamendo, LibriVox or Musopen, and the
links on a server's guide page could open an address with a user name
and password inside, or one that is not a web address at all. Now each
of them shows its button only for a plain web address, like the links
of a podcast feed.

**Signing out stops a title that is still opening.** If you signed out
of your Audiobookshelf server while one of its titles was still loading,
the player could appear afterwards with that title and the old server.
Now the title stops loading when its server goes. A podcast episode
from a feed keeps loading.

**Feed links with a password no longer open.** A podcast feed can name
its website, transcript or support page with a user name and password
inside the address. The buttons on the show and episode pages handed
that address to the browser as it was. Now such a link, and any link
that is not a web address, shows no button.

**Music plays at normal speed.** Songs from Jamendo, Musopen, archive.org
and your music server played at the default speed set for books, such as
1.5, while the player shows no speed for music, so nothing told you or
let you change it. Now music always plays at normal speed. A speed you
set for a title stays and counts again where that title plays as a book.

**Music from Project Gutenberg plays as music.** The recordings in
Classical and on the music page now play like other music: the player
shows their tracks with the buttons for songs, they play at normal
speed, and once heard they stand in Listen Again instead of Continue
Listening. A recording you started before moves there the next time you
play it. Its page stays the page of the work.

**Automatic downloads leave yours alone.** An episode you are
downloading yourself, have paused, or whose download failed is no longer
taken over by the automatic downloads, and so it is never deleted by
their cleanup, also when you start it in the moment they are about to.
Before, such an episode could become one of theirs and go a day after
you heard it.

**The catalogue from Mär Sync never reads without end.** If the service
named the same next page again, the app asked for it forever while its
memory grew. Now such a read stops and keeps the catalogue it had, and
so does a read longer than any catalogue can be.

**Settings of one device stay on it.** When the app syncs your choices
between devices, it now takes only the ones that are meant to travel,
such as sorts, favourites and the chosen stream of a station. A setting
that belongs to one device, or an access key, is never replaced by
another device's value.

**The Gutenberg catalogue comes in over a slow connection.** While
gutenberg.org is down, the app fetches its catalogue from a second
server. That server breaks off every few minutes, and the app lost
everything it had fetched since the last break. Now it keeps what arrived
and asks for the rest, so the catalogue comes in over several tries.

**The download ring moves on at the end of each track.** When a title
with several tracks downloads, the ring now stands on the share of each
finished track right away. Before, it could stop just short of it until
the next track sent its first bytes.

**Mär Sync tells an error from silence.** When the service or the proxy
in front of it answers with an error, such as 502, the Mär Sync page
now says "The service answered with an error." with the status behind
it, on signing in and on testing the connection; before, it said the
service did not answer. An answer that cannot be read says so. Only a
service that does not answer at all is called silent.

**Signing out of Mär Sync holds.** After you sign out, the app checks
that the sign-in is really gone from the device. If it could not be
removed, nothing syncs with it, also not after the app restarts, and
the app tries again to remove it at the next start. Only a new sign-in
connects again.

**A sign-in token never goes out without its server.** If signing out
of Audiobookshelf leaves the token behind without the server address,
Mär no longer hands it to any request after a restart, and the next
sign-in never uses it.

**A catalog title the index bars stays barred after a restart.** When
the index of the free catalog says a title must not be kept on the
device, that now holds after the app was closed, also if archive.org
answers first, and the daily update of the catalog takes effect while
the app runs. A title that one catalog of the service allows no longer
frees it where another catalog of the service holds it back. Until the
index has answered for the sources you have switched on, no archive.org
title can be kept; without Mär Sync nothing waits.

**Error messages name their code.** A message about a failure with a
technical cause now ends with the number the server or the system
reported, in brackets after the sentence, such as "The server refused
the request. (404)"; that number helps when looking into a problem.
Messages without such a number stay as they are, and none names a
type or a path. A feed the server refused shows its status the same
way, and none without one.

**Mär Sync waits for an update instead of retrying.** When the service
holds a kind of data in a newer form than this version of the app can
read, Mär stops sending that kind on every change and waits for an
update of the app; what it would have sent is kept, and the Mär Sync
page says why. A note that a newer version on another device left for
a kind this version does not know is kept as it is.

**Playlists in Listen Again.** Every music playlist you have heard now
stands in Listen Again on Start, on its page and in the car, ordered by
when you heard it: a playlist of your music server once it was started,
finished or shuffled from its card, and your own playlists whose home is
Music. Remove from Listen Again works on them as on the other tiles; a
newer listen brings them back. When you last heard one of your own
playlists travels with your choices, so another device ranks it the
same, and a playlist you just heard shows up on Start right away.

## v3.10 (Build 69), November 28, 2026

**A guide for one address at home and away.** The server guides now
explain how one name can reach a server both at home and on the road
(split DNS, a VPN such as Tailscale or WireGuard, or a reverse proxy),
so Mär never has to switch between two addresses.

**Similar shows.** Under the episodes of a show, a row shows up to six
related shows: first the ones the feed itself names, otherwise the top
shows of its genre in its language, headed "More from" and the genre. A
tap opens the show; nothing is subscribed. A feed with a login or a
private address never asks a directory.

**Smaller fixes.** With "Sync premium feeds" on, the premium feeds
settings no longer say that such a feed is never synced to a gpodder
server; with it off, playing an episode of a premium feed no longer sends
its address to the gpodder server. Search no longer shows "No matches"
in the moment before it searches. When Project Gutenberg is down for
maintenance, its rows say "Gutenberg is not answering right now." instead
of a reading error, and a Gutenberg title shows without its subtitle on
tiles. An AntennaPod import that cannot read part of the database now
says so instead of importing a part. Signing in to Pocket Casts no longer
follows a redirect, so your password never goes to another address, and
reading your Pocket Casts lists goes only to its own servers over https.
Subscribing during a gpodder sync
is sent with a second sync right after it. A sign-in whose server address
cannot be stored on the device keeps the sign-in before instead of
pairing the old address with the new access after the next start.

**Music from Project Gutenberg has its own rows.** The recordings in the
Gutenberg catalog that are music (about one in eight) no longer stand
among the audiobooks. Opera, chamber, piano and orchestral music is on
the Classical page, the songs, dances and marches in a row of the free
catalogs on the music page; both rows show the composer under each title
and lead to a page of all of them. A title you already started keeps its
place and its position. Search still finds them and names where they
stand.

**The catalogs are there after a cold start, even offline.** The rows
of the free catalogs (LibriVox, Project Gutenberg, archive.org, Old Time
Radio, classical music, netlabels, Musopen) are kept on the device and
shown at once when the app starts, also without a connection. A source
that fails keeps the row it showed last instead of emptying it, and the
rows of the start page now load at the same time instead of one after
another. Jamendo is not kept, as its terms ask. A Musopen recording is
only offered when its file lies on Wikimedia Commons.
With Mär Sync, the rows of LibriVox, the audiobooks of archive.org, Old
Time Radio, the netlabels and the 78 rpm shelves come from the catalog
of your own service when it carries them, in the same order and the same
daily turn, and archive.org is only asked when it does not.

**Project Gutenberg audiobooks start sooner.** Opening a Gutenberg
audiobook for the first time no longer waits until the length of every
part has been read: it starts after the first three, and the lengths of
the others are estimated from their file sizes and read in the
background. Until they are, the player shows the time left in the part
but not when the book ends, and no listening position is saved from the
estimate; the part and the place in it are kept on this device instead,
so a later start continues there, and they become the listening position
once the real lengths are read. If reading them fails, Mär tries again
when the network returns, when you come back to the app and at the next
part. A download keeps a book only with its real lengths; when Gutenberg
is not answering, the download says so. Resuming inside a book still
waits for the real lengths, which are now read several at a time.

**Clearer folder settings and a home for suggested folders.** The edit
sheet of a folder carries the folder's name as its title, and its
choices are short ("Newest per show", "All unheard"). A folder set to
play all unheard episodes says so under its play button. The podcast
settings have a place for suggested folders: a switch for the hint in the
folders row, and the preview of folders by topic, which opens there even
with fewer than eight subscriptions. When the key Mär holds for a Mär
Sync service is damaged, signing in asks like a changed key, with the
held one shown as not readable; when it only cannot be read right now,
the message says so and that the password was not sent.

**Another user on the same server.** When you sign in as another user on
the same Audiobookshelf, Jellyfin or Subsonic server, listening progress
the previous user had not yet sent stays with that user: it is no longer
sent to the new account, also not when Mär is closed during the sign-in
or the queue could not be read at the start.

**Folders by topic.** With eight or more subscriptions, the folders row
can suggest folders by topic, using the topic each show names in its own
feed. A preview shows every suggested folder with its shows; untick any
you do not want and create the rest, or create nothing. Shows already in
a folder stay where they are, and nothing changes without a tap. The
suggestion can be hidden on this device.

**When a source stops answering.** When Project Gutenberg's main server
answers with an error or asks for a pause, Mär asks Gutenberg's own
mirror once instead, for the title's record, its covers and its sound
files, so a Gutenberg audiobook opens and plays on; a file that is gone
stays gone. Radio Browser is asked at its one remaining server and then at
its general address; the two servers that no longer exist are no longer
tried. When the radio catalog does not answer while you are online, the
Radio tab says that the source did not answer instead of asking you to
check your connection, and stations that are still shown from before
carry a line saying so.

**Settings for each folder.** Editing a podcast folder now offers three
settings of its own: whether its play button starts the newest episode
of each show or every unheard episode, oldest first; whether its tile
shows the number of new episodes; and the order of its shows, by newest
episode, by name or your own. The folders themselves can be sorted on
the page of all folders, by recent updates, name or most unplayed, and
their row follows the same sort. Settings and sort travel to your other
devices like your other choices, and a deleted folder takes its settings
with it.

**Edit a folder.** The menu of a podcast folder offers Edit Folder: the
sheet it was made in, with its name and its shows chosen, to add and
remove shows and rename it. Saving changes that folder. Create and Save
stand at the top right of the sheet, where a sheet confirms. The footers
of the two switches of the subscriptions say plainly what each does.

**Heard last after the end.** When a title has played to its end and
nothing waits, the mini player names it as heard last instead of saying
that nothing is in Up Next, and an empty mini player says so once. A
title that cannot be opened leaves it as it was.

**Musopen plays the whole work.** When a movement ends and Up Next is
empty, the next movement of the same work follows, in the order of the
Musopen page. What waits in Up Next comes first. Movements follow by
their number, so a work of more than nine movements keeps its order, and
a movement that is missing ends the work instead of being skipped. When
Mär was restarted and the Musopen page has not been opened since, the
catalog is read once while the first movement plays, so the next one
follows without a pause. Movements written
after a comma or in small Roman numerals count too.

**Statistics that add up.** Most Listened Shows counts the time measured
while you listen, the same time Total counts, so the shows never add up
to more than Total. A show nobody can name no longer stands as one
unknown show. Where only this device's shows are counted, the footer
says so. The import guides translate Other apps (OPML) and no
longer list Spotify, which gives nothing to import.

**The Podcasts tab in a new order.** The folders stand under the new
episodes and above the subscriptions, as one row of two tiles with the
next one at the edge, and their heading leads to a page of all folders.
The subscriptions show six shows before the link to all of them. Browse
appears as one row once you follow a show, and its heading says Browse
everywhere. The two switches of the subscriptions are
called Show premium feeds in the subscription list and Show Pinchflat
feeds in the subscription list.

**Marks of one size.** The marks on a cover share one size: the
downloaded mark no longer stands larger than the others and covers the
title printed on a cover. In lists, the offline mark stands on the same
disc as the downloaded mark. A failed download is marked in orange,
like a feed that refused access. The AirPlay mark of the mini player
stands as clear as the pause beside it on every background. A show you
follow carries the lock of a premium or refused feed among the search
results too.

**Small repairs.** The listening history says when it cannot be read
instead of showing an empty page, and it and the book page follow every
listening event at once. The books tab no longer misses a listening
event that comes before its first load. Catalog answers from the
Internet Archive that belong to another search are refused. Mär Sync
follows no redirect to another server, and a held service key that
cannot be read right now stops the sign-in instead of being replaced. While
that key cannot be read, nothing is kept under another name, and a
device restored from a backup keeps what it did before its first contact
with the service.

## v3.9.1 (Build 68)

**Jamendo and Podcast Index work again.** The app's keys for the two
services were missing from 3.8, so Jamendo showed nothing and Podcast
Index was off. A build without them can no longer be made for the store.

**The drawn Musopen cover everywhere.** A recording's drawn cover is its
cover on every surface: on its tile and page, in the player and the mini
player, in lists and their collages, on the lock screen, in CarPlay and in
the widget. Its colours come from Goethe's colour circle, every composer
with a pair of opposite colours of his own, twelve pairs on 24 places
instead of three, running round the circle instead of through grey, and
its text is white or dark as it reads best.

**Composer, work and performer agree.** The tile, the page, the cover and
the player of a recording name the same composer, work and performer.
The uploader no longer shows as the artist, "Unknown author" no longer
shows twice, and La Traviata names Verdi.

**The Classical page.** It holds two sections, Musopen and Shellac.

**Browse leads with all three kinds.** On Start the first tiles show an
audiobook, a show and music, audiobooks and radio plays take turns, and
Musopen stands among the music. The Browse page begins with the books.

## v3.9 (Build 67)

**Rights with their seal everywhere.** The page of an album or a
recording and the player name a catalogue title's rights as the
audiobook page does: a stated licence or public domain with a seal,
otherwise the terms by the year of the recording, or that the source
states no rights. Before, the page showed a grey capsule and the player
a seal only beside a stated licence. Tiles stay without rights.

**Tab names where they fit.** The tab bar shows a tab's name only where
it fits whole and the text is below the accessibility sizes; otherwise
the symbol stands alone and larger. In landscape the name stands beside
its symbol, so the bar keeps one line and stays low. Settings, General,
Labels in Tab Bar turns the names off on this device. A long press on a tab
shows it large, and VoiceOver names every tab as before.

**Musopen recordings.** Classical recordings of the Musopen collection on
Wikimedia Commons, public domain and CC0 only, and what its owner marked
public domain, named so: a Musopen row in Browse, on the Music tab and on
the Classical page, and a page with every recording behind its heading,
ordered by composer and work, the single parts of an orchestra recording
at the end. A recording plays on tap, downloads from the menu of its tile
or its page and names its licence on its page, where it counts as one
track. A recording has no picture, so its cover is drawn: a soft diagonal
between two colours that belong to its composer, the same on every
device, with the composer's initial large in a corner and the composer
and the work on it, on its tile, its page and in the player. Musopen has
its own switch under the sources and under the rows, and the map of the
areas names it among what needs no account.

**French.** Mär speaks French, in the app, in Siri's phrases and in the
system's questions, read by a native speaker. Spanish and Italian follow
once a native speaker has read them.

**Audiobooks download while you listen.** A new setting under Audiobooks,
Download While You Listen (off by default): an audiobook you start and the
books in Continue Listening download in full on Wi-Fi, within the space you
choose (2, 5 or 10 GB). When the space is full, the book you have not
listened to for longest is removed; a book is removed a day after you
finish it; with less than 2 GB free nothing downloads; books you
downloaded yourself never count and stay. With Download Next Book in
Series Automatically, the next book of a series follows when you finish
one. The switch that starts the next book is now called Start Next Book in
Series Automatically.

**Switching between two music servers of one kind.** When you move from
one Subsonic server to another, what this device kept for a title under
the first one (position, downloads with their covers, Up Next, the rest of
a started album, history) no longer shows for a title of the second that
happens to have the same id; back on the first server it is all there
again. A playlist that travels from another device shows a title only
where its music server is set up here; the title stays in the list.

**Folders for podcast shows.** Podcast playlists are folders of shows now.
A folder stands in the Folders row of the Podcasts tab with the covers of
its shows, the number of new episodes and a play button; its page plays or
shuffles the newest unheard episode of each show. A show goes into a
folder from its page, and "+" makes a new one. A show in a folder leaves
the subscription grid. A playlist of podcast episodes becomes the folder of
their shows once, the same on every device, and the episodes you had not
heard yet go to Up Next. A playlist with an episode from your own
Audiobookshelf server stays a playlist with all its episodes, and stands
on the Podcasts tab under the folders.

**Repeat in music.** The player's music row has a Repeat button beside
the others: a tap goes from off to the list to one song. One song plays
again at its end; the list starts again once nothing else follows, after
what waits in Up Next. Repeat stays as you set it on this device, and the
car and the lock screen show the same.

**Radio Catalog.** The station directory has one switch, Radio Catalog, on
the Radio card of your sources; the radio page keeps only Your Own
Stations. With the catalog off, search still finds your saved and your own
stations. Whether the Radio tab shows is its own setting, as before.

**Catalog audiobooks offline.** Audiobooks from the free catalogs can be
saved for offline listening where their source allows a copy: LibriVox
recordings, Project Gutenberg readings marked public domain, and Internet
Archive items with a stated licence. Netlabel releases and 78s with a
stated licence download from the menu of their tile or their page, as
Musopen recordings do, also in the 78s row of the Music tab and in
Browse. Jamendo music stays streaming only. A page with
one episode or one track now says so in the singular.

**Jellyfin with Quick Connect.** When your Jellyfin server offers Quick
Connect, its source page shows Sign in with Quick Connect. Mär shows a
code; enter it in Jellyfin where you are already signed in, and Mär signs
in without your password. The access stays in the keychain. A code that
is no longer valid says so, and a sign-in the server ended asks you to
sign in again.

**Siri plays whole shows and shuffles lists.** Ask Siri for a show and it
plays the episode you began, or else the newest one you have not heard.
A playlist asked for shuffled now starts shuffled. Tapping an audiobook in
Spotlight opens its page without starting playback.

**A paused download stays with its server.** Signing in to another server
ends the downloads that were paused or running for the one you left, so
none of them continues against the new server.

**Add Chapter.** The menu of an audiobook puts one chapter at a time at
the end of Up Next, so chapters can take turns with episodes. The entry
names the chapter it adds, the one you stand in first, then the one
after the last added. A chapter name without a number of its own gets its
place in front ("9. He Did It"), never a second one. A chapter you have
heard past in the meantime leaves Up Next. Books whose chapters follow
their files now show the chapter names the server gives instead of
"Part N of M".

**No hint about this device's own playback.** After leaving the app
while it played, the mini player could name this very device as another
one for up to a minute and a half. Unsubscribing a show now also clears
its download settings on this device.

**Servers at home when local network access is off.** If iOS keeps Mär
from your local network, connecting to a server at home now says so and
offers a button to the app's settings, where Local Network can be turned
on, instead of a general error.

**The mini player always stays.** With nothing loaded it shows the first
title waiting in Up Next, or the one you heard last; a tap opens Up Next.
The line under the gain now says it does less with a strong sound preset.

**Small things you see.** The second line of the mini player is easier to
read on glass. When your sign-in cannot be read yet after a restart, the
sources say it will be read once the iPhone is unlocked, instead of a
made-up address. A playlist with nothing to play right now says so with
an info sign rather than a warning. Turning on automatic downloads after
adding a "next episodes" rule to a playlist downloads the show in order.
The page of all playlists keeps its title when its last list goes. At the
largest text sizes the Continue widget gives its title two lines. On the
Mac, pages show no scroll bars, also with a mouse or with scroll bars set
to always show.

**Up Next keeps a title until it plays.** A title you put in Up Next now
leaves the list once it actually starts playing, not when it opens. If
its stream fails, it stays in Up Next and playback moves on to the next
one; it is tried again when you open it yourself or your network changes.

**Sound without distortion, faster sign-in, music search offline.** A
strong preset together with full gain no longer overdrives: where the
preset already lifts the voice, the gain gives way, and the curve shows
what you hear. Signing in and out no longer waits for the system's search
index. Offline, a found playlist or artist on a music server opens as
itself instead of as an album.

**Automatic downloads and private feeds.** Switching on Newest for a show
now fetches what comes out from then on, not the backlog: the moment of
switching on was compared in the wrong unit. A private feed's address no
longer stands in the app's settings as the name of its artwork entry; an
entry like that is removed. Feeds from Supercast and Supporting Cast,
whose address ends in your personal key, now count as private: they stay
on this device and are never sent to a directory or shared. The widget
no longer brings back the titles of a server you just left.

**Continuing on another device keeps the later stand.** A device that
holds a title without playing it now moves to where you stopped on the
other device, as soon as that stand arrives. A device whose clock runs
ahead no longer wins against a later hand-over: every stand is stamped
past what the device has already seen of that title, and an hour you
listened offline still counts by its time. An old pause from the other
device no longer moves a device back.

**Browsing the catalogs shows covers.** The pages and shelves of the free
catalogs (LibriVox, archive.org, Old Time Radio, Project Gutenberg,
Jamendo and the music areas) now leave out a title without a cover: one
whose source names no picture, or whose picture turned out not to be
there. A title on screen stays until the page loads again, nothing
disappears while you are offline, and a missing picture is asked again
after 30 days, since archive.org often adds one later. Search still finds
every title, and Continue Listening keeps what you heard.

**Keep all automatic downloads.** Keep downloaded, for one show or for
all shows, now also offers All: the automatic download then loads every
episode it is meant to and removes none to stay under a count; episodes
still go a day after you finished them. In order, All can mean the whole
archive from where you are, and the setting says so. Like the count, All
stays on this device.

**Shared links open on every device.** A link to a public podcast now
opens the episode or show whatever this device knows about the feed, also
when you marked the show as premium here or its sign-in cannot be read at
the moment. To find the episode, the app reads the shared feed without
any of your sign-ins, server headers or cookies; once the show opens, its
page reads the feed like any other. A feed that asks for a sign-in says
so instead of opening an empty page, unless you follow it, then its show
opens. Sharing still offers no link for a feed that stays with you.

**Single chapters in Up Next.** In the chapter list of an audiobook, a
long press on a chapter puts it next or last in Up Next. It plays from
the start of the chapter, or from where you are when you are inside it,
and stops at its end; then whatever follows in Up Next plays, so a book's
chapters and podcast episodes can take turns. The book keeps its one
position, and the end of a chapter never marks the book as heard or
starts the next book of the series. If the server's chapters change so
that the chapter no longer begins where it did, the entry says Unknown
Chapter and is passed over instead of playing another chapter. A chapter
before the position your server holds asks before it moves that position
back. Podcast episodes do not offer their chapters. The chapter list in
the player offers the same. A chapter that plays stays in Up Next until
its end, out of sight, so the app continues it after a restart; Next
never starts it again, and a jump out of the chapter takes it out.
Marking a book as heard after its last chapter played as an entry keeps
it heard. The parts of a LibriVox book carry the names of its sections
instead of Part 2 of 17.

## v3.8 (Build 66)

**A tidier player.** Under the playback buttons there are now four:
speed, sleep timer, sound and More; for music the queue stands where the
speed is. More holds the parts, the queue, bookmarks, adding to a
playlist and marking as heard. Tapping the line with the part, such as
Part 2 of 3, opens the parts. The skip interval moved to Settings,
Playback, where music has its own; what you chose stays. On the iPhone
the buttons show their symbols, on the iPad symbol and word, and
VoiceOver says every name. At the largest text sizes the line under the
title shows only the time left in the part, the sleep timer no longer
breaks its word, and AirPlay stays on screen. The cover's colour now
fills more of the background before it turns dark, and in the light
appearance it shows its tone more clearly; a sound setting, a speed
other than 1× and a running sleep timer stay visible there too.

**A quick second tap on another title keeps it playing.** When you tap a
title and then another one while the first is still checking the
network, the first no longer stops the second once its check returns.

**A server you remove on one device takes its headers along everywhere.**
Removing a known server by hand already removed its custom headers. When
the removal reached another device through Mär's iCloud sync while that
device's keychain did not follow, for example with iCloud Keychain off,
the headers, which can hold an access secret, stayed there and brought
the server back into the list of servers with headers. They now go with
it.

**A second feed at nearly the same address no longer replaces a show you
follow.** Two feed addresses that differ only in the case of their path,
or in a parameter Mär does not tell apart, count as one subscription.
Subscribing to the second one used to take over the show you already
followed, with the new feed's title and address, and the first feed was
no longer fetched. Now the show you follow stays as it is, and Mär says,
under Already subscribed, that the address counts as that show. An
address of the same feed, over http or with a tracking parameter, still
just refreshes it.

**A private feed with its key in the path stays on your device.** A feed
address whose path carries a part such as private, token or secret
followed by more, as some paid feeds do, is no longer sent to the
podcast directory, left out of a shared OPML export, and not shown on a
shared maer.fm link, like an address with a key in its query.

**The hint to unlock the device names what you started.** When a title
cannot start before the device has been unlocked once after a restart,
the hint now says book, episode or title instead of always episode.

**In the car, a title that cannot start says why.** When a book, an
episode, a list or an album you tap in CarPlay cannot start, for example
offline and not downloaded, the car shows the reason with OK instead of
the player with another title or none.

**Downloads in the car for podcasts and music too.** The Podcasts and
Music tabs in CarPlay now have a Downloads page, like Audiobooks, as soon
as something of that kind is downloaded. It lists the same titles as the
app's own Downloads page, in its order: episodes newest first, songs by
title.

**Listen Again orders albums the same way everywhere.** Start, the
Music tab, the full Listen Again page and the car now date an album by
when your music server last saw it played, also on another device, and
fall back to when this device played it. Before, the car and the Music
tab only knew this device, so the rows could differ.

**The car remembers what you last heard.** When Mär starts in the car
without being opened on the phone, it now loads your last title paused,
as the app does at start, so the player has something to continue.

**The car shows its tabs right away.** When you connect, the tab bar
appears at once with a tab for each area that is on and set up, and each
tab says it is loading until its content arrives. Before, the screen
stayed empty until every tab had loaded. A tab whose area turns out to
hold nothing leaves again a moment later.

**Shuffle in the car.** While songs of an album or a playlist play, the
car's player has a shuffle button. It mixes the rest of what you
started, and a second tap puts it back in order; what you added to Up
Next yourself stays where it is. The next album or playlist you start
plays in order again.

**Appearance set back to System follows the system again.** After
choosing Dark or Light in Settings and then System, the open settings
stayed in the former look and did not follow when the system switched
between light and dark. The choice now applies to the whole window, and
every sheet takes it from there.

**Signing out while a book plays keeps the last position.** Pausing,
stopping, or a call that interrupts playback now saves the position on the
device before it is sent to the server. Signing out of Audiobookshelf
during playback, or stopping without a network, then sends exactly that
position once the server is reachable again. Before, the next start sent
the position from up to five seconds earlier and dropped the newer one.

**New episodes of Audiobookshelf shows go into Up Next.** A show on your
Audiobookshelf server that is set to add new episodes to Up Next now does
so, like your feeds. The app remembers which episodes it has seen of each
show, so an episode that came out while the app was closed still counts
as new; the first refresh after a show appears adds nothing. Subscribing
again to a show you already follow adds its new episodes too. A book or
an Audiobookshelf episode you finish elsewhere leaves Up Next also when
Mär was closed meanwhile: the app remembers which titles the server held
as unfinished. Signing out, or switching to another server or account,
forgets what the former one held, so the next account's titles are
compared only with its own and nothing leaves Up Next by mistake.

**The sentence under the Jellyfin switch says what happens.** It no
longer says Subsonic has to be off: your Jellyfin albums, artists and
playlists appear in the Music tab beside those of a Subsonic server.

**Sound effects for each device.** In the player's row under the
playback buttons, Effects opens a sheet for the device the sound goes out on now: Original,
Spoken Word, Old Recordings or Fuller, each but Original at a strength
from 1 to 4, and a volume boost of up to 6 dB with a limiter that keeps
loud passages clean; Original also takes the boost back to 100 percent.
A curve at the top of the sheet shows what the setting does to the
sound, from bass to treble, and VoiceOver says it in words. The choice
stays with that device, so
headphones, a hearing aid and the car each keep their own. Settings,
Playback, Sound holds the default for other devices and every device Mär
has played on; a car is listed as CarPlay with its name. Sound effects do
not work on stations, nor on a title the server converts while it
streams; the sheet says so, and a downloaded title works. When the audio
of a title cannot be read, the sheet says that instead, and the choice
still applies from the next title.

## v3.7 (Build 65)

**A station link that does not load opens the station's page with
Retry.** When the station catalog does not answer, because the device
is offline or the request failed, the link opens the radio page that
says it could not be loaded, with Retry; once the catalog answers, the
page becomes the station's page. When Radio Browser is off in Settings,
the page says so instead of offering Retry, and the catalog is not
asked. Only a station the catalog does not know says that the link
can't be opened. Before, all three said the same sentence as a link
built by hand.

**The source now lives on GitHub.** The public source of Mär is at
github.com/maer-lzs/maer and the sync service at
github.com/maer-lzs/maer-sync. The guide for Mär Sync in Settings links
there, and the READMEs, the end-user agreement and the additional
license terms name GitHub as the place of the source.

## v3.7 (Build 64)

**Share a podcast, an episode, a station, a free audiobook or a Jamendo
track as a link.** Their pages have a share button. The link points to
maer.fm and carries everything after the `#`, so the title, the
subtitle, the cover and, where there is one, the audio address never
reach maer.fm itself; it holds no tracking. The share sheet shows the
cover. Opened in a browser, the page shows the title and the cover,
plays the audio from its own address and points to Mär in the App
Store; a Jamendo track is not played there, the page names Jamendo and
links to the track on Jamendo. Opened on a device with Mär, the link
opens the same page in the app without starting playback; a link the
app cannot read says so in one sentence. Nothing from your own servers
is shared, nor a premium feed or an address that carries a key or a
password, and no button appears for them.

**A Jamendo track's page shows the track's name.** The row of a Jamendo
track on its page showed the end of its stream address instead of the
track's name, including a value that belongs to the app. The row now
shows the name, and no part of the stream address is shown.

**Audiobookshelf: sign in with single sign-on.** When a server offers
single sign-on (OpenID Connect), the sign-in form shows a button of its
own under Connect, with the server's text or "Sign in with SSO". It opens
the provider's page in the system's sign-in window and returns to Mär
with the server's long-lived token, the way the Audiobookshelf app does.
The cookies of the sign-in stay in a session of their own and end with
it. A cancelled window says nothing; a failed sign-in says in one
sentence what failed, for example that the server does not allow the
return to the app. A server that only hands out expiring tokens is not
signed in yet, and the app says so. The system's own sign-in question
now names the app Mär.

**Signing in to Audiobookshelf with a password no longer leaves a
renewal token in the app's cookies.** The server answered a password
sign-in with a cookie that holds a renewal token for 30 days. It stayed
outside the keychain and went along with every later request to that
server. The sign-in now asks the server for its tokens in the answer and
runs in a session of its own whose cookies end with it, and at its start
the app removes such a cookie an earlier version left, together with the
server's sign-in method cookie, and no other cookie.

## v3.6.4 (Build 63)

**A feed can no longer make the app write or delete outside the
downloads.** The folder of a download was named after the id its feed
gives the episode. A crafted id could lead out of the downloads folder:
downloading wrote there, and deleting the download removed the folder it
pointed at. Every download now lies in a folder of its own directly
inside the downloads, whatever its id says. An episode whose id is an
address, which could count as not downloaded after a restart, keeps its
download now, and episodes downloaded before this version are found
again while their files are still on the device. A finished download
stays known to the app when the small file that names its title is
missing from its folder.

**A stream with a sign-in never goes to an address it could not check.**
When the app cannot find out where a stream of your server or a premium
feed ends, playback stops at that file with a hint, and the next tap on
play asks again. Before, it played from the known address, and a
redirect there took the sign-in along.

**Siri says when there is nothing to continue.** Asking Siri to continue
listening on a device that has not played anything yet now says so
instead of reporting success. A request that waits for the library more
than two minutes no longer starts a title later, and a link that is not
the widget's own form no longer starts anything.

**Two actions that reach every device ask first.** Marking all episodes
of a show as unplayed and deleting a Mär playlist from its own page now
ask before they act, as deleting a playlist already did on its card.

**The sources overview shows a new sign-in at once.** After signing in to
a music server, the overview no longer says that one is needed until you
leave the page.

**CarPlay no longer shows an empty screen after a quick disconnect.** When
the car disconnects while CarPlay is still setting up and connects again,
the tabs now appear; and tapping Up Next twice shows one list.

**An Audiobookshelf library that loads only in part no longer clears
books.** The app keeps the library as its offline copy, and clears what
belonged to books that are gone, only when every book arrived. A page
that comes back short in the middle no longer stops the loading of the
rest.

**A book with a file that cannot be reached stops there instead of
ending.** When a file in the middle of a book cannot be played at all,
playback now stops at its start with the usual message, and the book is
no longer marked as finished.

**A title that could not be loaded no longer counts as playing.** The
player no longer shows it as playing, tells your other devices it plays
there, or counts a start for it; the message about the load stays.

**gpodder no longer loses listening positions at a first sync or after
signing in again.** A position the server sends for an episode the app
does not know yet waits until the episode is there, and signing out or
switching accounts starts the listening history from the beginning.

**The free catalogue no longer lists every title twice after a month.**
The monthly full refresh of the catalogue now replaces the list instead
of adding to it, and a list that already holds titles twice is cleaned
once.

**A download with a missing file no longer counts as downloaded.** A
title counts as downloaded only when every file lies on the device. A
download that lacks one fails with the usual message, and a title marked
as downloaded by an earlier build with a gap can be downloaded again.

**A slow server no longer gets a playlist twice.** Creating a playlist,
adding songs, removing a song, reporting a play, adding a podcast to
Audiobookshelf and sending gpodder listening states now go out once when
the answer leaves open whether they arrived. Removing a song from a
server playlist now checks that the same song still stands at that
place, so another song can no longer be removed by mistake.

**Sleep until the end of the chapter stops at the end of the title.**
When the chapter ends together with the episode or book, playback now
stops there instead of starting the next title without a sleep timer.

**Play starts quickly, and a pause you make while it starts wins.**
Pressing play waits at most one and a half seconds for the server, as it
was meant to; on a slow network it could wait much longer. A pause, a
stop or another title chosen during that moment now wins over the start,
and the same holds when the app follows another device or continues from
Siri or a widget while a title is still being looked up.

**The shared podcast export keeps private addresses out.** The safe
export now also leaves out feeds from your own server (a Pinchflat mirror
or any server you entered), feeds whose address carries a key or password
under another name, `pwd` or `hmac` among them, and episode addresses
that carry one. The podcast
directory is asked about none of them either. A feed whose address only
looks like it, with a word such as author or keyword in it, stays a
public feed. The export asks before it leaves out private feeds and now
calls them so, not premium feeds.

**Subscribing during a refresh of all podcasts sticks.** A show you
subscribe to or unsubscribe from while all feeds are being refreshed now
stays as you left it. Before, the refresh wrote back the list it started
with.

**Another user is another account.** When you sign in as another user at
the same Audiobookshelf, Jellyfin, Subsonic or gpodder address, the app
now forgets the sign-in of the user before, clears what belonged to that
account from the device, and no longer sends its waiting listening
positions to the new account. This holds also on a device that was
signed in before this version, and in the music and gpodder settings when
only the user name changes. Changing only the gpodder address no longer
sends the stored password to the new server. The music pages load the
new account's lists and no longer show the playlists of the one before.

**A Jellyfin audiobook starts where you last listened, on any device.**
The app now tells the server when it wrote your position and reads that
moment back. Before, the server's position had no time, so a device
always started from its own older position instead of the newer one from
another device. The same holds for albums, playlists and books on a
Subsonic or Navidrome server: the app asks the server's bookmarks every
time it opens one, and writes none while it could not read them. A
Jellyfin audiobook library with more than 500 files now shows every
audiobook with its full length.

**What could not be read is not treated as empty.** When the app starts
before the device is unlocked for the first time, or reads a mark of its
own wrongly, it no longer empties or overwrites your listening positions
with what it holds in that moment: it only adds what is newer and
removes nothing until the positions read again. The same holds for Up
Next and for the catalogue titles the app keeps: what you add in such a
moment goes in front of the list, which stays.

**A listening position that arrives while the app starts stays.** When
the app clears positions at its start that an earlier build left behind,
it now removes only positions that were there before the start. Before,
a position that arrived from your account in that moment and carried an
older time could be removed with them.

**An episode page with a broken chapter list opens.** A chapter list
from a feed with an impossible chapter start, or a length from
archive.org that is no length, no longer closes the app; such a chapter
is left out and such a length counts as unknown.

**Your own headers for a server.** The settings of every server now have
a section Custom Headers under the sign-in, for what a guard in front of
the server asks for, such as Cloudflare Access, Authelia or Authentik.
The headers are kept in the keychain, reach your other devices through
the iCloud keychain, and go only to that server, never along a redirect
to another one. When a connection check fails because such a guard
answered, the page says so. A server's address written in another way
(capital letters, `:443`, a slash at the end) keeps the same headers,
and changing an address to that of another server with headers of its
own leaves both servers their own. A server at an IPv6 address keeps its
headers too, and when the headers cannot be saved, the page says so. When
the app cannot find out where a stream or a download of such a server
ends, it does not start it, so the headers never follow an unknown
redirect.

**A book whose next file cannot be reached waits visibly and stops at
that file.** When a jump or the next file of a book waits for the server
to say where its stream ends, the player shows that it is waiting, and
it waits at most ten seconds for that answer. When the sign-in for the
next file cannot be read until the device is unlocked, playback stops at
the start of that file with a hint. Before, the jump showed nothing while
it waited, and the book could end at the file before, marked as finished.

## v3.6.3 (Build 62)

**A sign-in no longer follows a stream to another server.** When a
private feed or your Audiobookshelf server passes a stream on to another
server, a file host for example, the player now asks where the stream
ends before it starts, and gives the sign-in only to the server it
belongs to. Before, the player sent the sign-in along to the server the
stream ended at. Starting such a title takes one short request more,
and so does each next file of a book as playback comes near it;
downloads were not affected. When that request fails, the player
plays from the known address as before.

**A book that cannot go on says so.** When play cannot build a book
again after one of its files failed to load, or the next file of a
book cannot be reached until the device is unlocked, the player stops
with a hint. Before, it could show that it plays while nothing played.

## v3.6.2 (Build 61)

**CarPlay is new, for every medium.** Home comes first and carries the
rows of Home in the app, each as a row of covers: Continue Listening,
your routines, Up Next, Listen Again and the latest episodes. Audiobooks,
Podcasts and Music each have a tab when you use them, and each begins as
it does in the app: the books and the episodes you are listening to, and
your playlists with their covers; below them your downloads and all
books, new episodes and your shows, recently played, albums and artists.
Radio gets its own tab where the car allows one more. The lists keep up
while you drive. The player offers Up Next whenever something waits
behind the title, and the speed for books and podcasts.

**A sign-in is attached only to its own server's addresses.** The
sign-in of a private feed, the token of your Audiobookshelf server and
the sign-in of Pinchflat are now attached only to addresses of the
server they belong to, and never from https down to http. Before, the
sign-in of a private feed was attached to every address an episode's
audio file was hosted on. A private feed whose files need the
same sign-in on a different server no longer plays from there.

**A paused download continues with its own source.** Resuming a paused
download asks the source that download began with. Before, it asked the
source of whichever download had started last, so a paused book could be
continued against the music server. When its source is gone, the download
says so instead of staying paused.

**A jump no longer hits the title that is playing.** Starting a book from
the beginning, tapping a chapter or a song of a title that cannot open
(offline and not downloaded, for example) leaves the playing title where
it is. Before, the jump moved the playing title and saved that position.

**A title you left stays stopped.** Pressing play and opening another
title right after it could start the first title again beside the new
one, without a player bar. A title that was stopped now stays stopped.

**Settings in iCloud are no longer deleted by a half-finished fetch.**
When the first fetch of your choices from iCloud was interrupted, or you
changed something while it ran, the entries it had already read could be
deleted in iCloud for all your devices. They are kept now. This only
concerned devices that sync through iCloud without a Mär sync service.

**The address of a private feed stays with you.** Loading the older
episodes of a show asks the podcast directory with the feed's address.
For a private feed, one whose address carries a token or a sign-in or
that you marked as premium, the directory is no longer asked, and the
button for the full history is not offered there. Before, the address
went to the directory with its token. The list of your subscriptions
you export to share now also leaves out an address that carries a user
name or a password before its host.

**A malformed feed address no longer closes the app.** A feed address
whose query held a pair without a name, such as a lone "=", closed the
app at every sync and at every start, on each device of the account that
had it. Such an address is read like any other now.

**An impossible episode length no longer closes the app.** A feed that
gave an episode a length that is no number, or an endless one, closed
the app when the episode's row or the large player was drawn, and kept
the subscriptions from being saved. Such a length now counts as unknown,
also for episodes that are already stored.

**A radio station looks right in the Continue Listening widget.** For a
station the widget shows the picture the player shows, its logo or the
app's placeholder. Before, it showed the station's small web icon,
enlarged and blurred.

**Deutschlandfunk and Deutschlandfunk Kultur show their square mark
again.** Since version 3.5 the two stations carried their long word
mark, which stood as a thin strip on the station's card, in the mini
player and on the lock screen. They carry the square mark again, also
in the car.

**Listening on an older version of the app is kept.** If you went back
to version 3.2 or older and listened there, that listening now shows up
after you update again, wherever it is newer than what the app held.
A title the app held nothing of comes back when you listened to it
there after this version first started. The app also no longer reads
these old entries before its first screen.

**A new server of the same kind brings its own colors.** After you
switch to another Audiobookshelf, Jellyfin or Subsonic server, the
player no longer takes its background colors from a cover of the old
one until the app restarts.

**New episodes can go into Up Next by themselves.** Each show's settings
have "New Episodes to Up Next": Off, Top or Bottom, and the podcast
settings set it for all shows. An episode that comes out after you switch
it on goes into Up Next when the app refreshes your feeds, unless you
heard or started it. One you take out of Up Next does not come back.
Switching it on adds nothing that is already there. The choice reaches
your other devices; Up Next stays on each device, so each adds on its own
refresh. Shows from your Audiobookshelf server follow in a later build.

**Finished elsewhere leaves Up Next.** An episode or book you finish on
another device, in gpodder, on your Audiobookshelf, Jellyfin or Subsonic
server, or one an import marks as heard, now leaves Up Next, as it does
when you mark it here. One you put back into Up Next after hearing it
stays until it is marked again.

## v3.6.1 (Build 60)

**Covers from servers reached over http appear again.** Audiobookshelf,
Jellyfin, Subsonic and Navidrome servers you reach only over http, for
example over Tailscale or at home without a certificate, showed no covers
while their audio played. The app asked them over https. A server you
entered now keeps the address you entered for its covers, and a Pinchflat
feed on such a server loads too. Covers and feeds from elsewhere still go
over https.

**Your place no longer jumps back with several devices.** Playing on
after a pause no longer moves you back to a position this device saved
before; only a newer position from another device moves it. A device
that only has the player open, like a Mac, no longer sends its old
position when it goes to the background, closes the player or gets a
pause from the lock screen or a media key. Playing
on from AirPods, the lock screen, CarPlay or after a call first looks
for a newer position, as the play button does.

**Playlists stand where they belong.** A playlist of music stays in
Music, one of podcasts appears in Podcasts and one of audiobooks in the
library, each as a short list with a way to all of them. Routines and
playlists that mix kinds stand on Start as a list with a play button on
each line, so Start keeps one row of large cards.

**The Continue Listening widget uses its whole height.** In the medium
and large widget the titles share the space under the heading instead of
standing at the top, and their covers grow with them. In the small
widget the cover takes three quarters of the height, and the title
stands below it on the colour of the cover's lower edge, as on the cards
on Start, so it stays readable.
While something plays, the medium widget shows it on its cover in the
left half and the other titles to continue in the right half.

## v3.6 (Build 59)

**A new music server address keeps what belongs to the old one.** An
album or audiobook downloaded from now on keeps its cover offline after
you change the address of your Jellyfin or Subsonic server or sign in to
another Audiobookshelf server, and a
"finished" mark that was still waiting to reach the old Jellyfin or
Subsonic server waits for it instead of being sent to the new one and
lost there. Pending Updates on the Audiobookshelf page counts only what
that server can be sent now, not titles of other sources or marks
waiting for another server.

**A private feed waits for its sign-in after a restart.** Until you
unlock the device for the first time after it started, the app cannot
read the sign-in of a private or paid feed. A refresh in that time no
longer asks such a feed without it, so the feed is not counted as
refusing you; the free copy of a paid show is not followed next to it;
a show is not set aside as not followed; and the picture of a paid show
in a routine does not travel to your other devices. An episode of such a
feed is not downloaded or streamed without its sign-in either: an
automatic download takes it at the next refresh after the unlock, and a
start in that time asks you to unlock the device once instead of saying
the episode could not be loaded. The next refresh after the unlock asks
again.

**Downloads keep their covers when your server moves.** A cover from
your Audiobookshelf, Jellyfin or Subsonic server is now stored by the
picture it shows, not by the server's address. When the server gets a
new address, a downloaded title keeps its cover offline. Covers from
before this update are still shown and move over on their own. When
you switch to another server or sign out of Audiobookshelf, the
covers of the former one that are not part of a download are removed,
so no title of the new server shows one of them. When several views
ask for the same cover of a Subsonic server at once, they now share
one download, and its colors are worked out once.

**The list of downloaded covers keeps no sign-in.** The app remembers
which covers your downloads keep, and that list held each cover's full
address, with the sign-in your server adds to it. It now keeps the
address without it, and a list from an earlier build is rewritten
without it at the next start.

**Artist biographies and album notes read like other descriptions.**
Characters a music server sends as codes, such as "&amp;" or "&#39;",
show as the characters they stand for, and paragraphs stay paragraphs.

**A new music server address signs in anew.** When you change the
address of your Jellyfin or Subsonic server, the app forgets what the old
server gave it and signs in to the new one, instead of sending the old
access along. The password field empties too, so the password of the old
server does not go to the new one; a password you type for the new
server stays. Signing in
to an Audiobookshelf server again works the same way: the sign-in no
longer carries the access of the server you used before, and a sign-in
that fails leaves you connected as you were.

**Siri plays your audiobooks, podcast episodes, stations and playlists
(iOS 27 with Apple Intelligence).** Ask Siri to play an audiobook of your
Audiobookshelf library in Mär by its title or author, an episode of a
show you follow by its feed by its title or the show's name, a station
you keep (a favorite, one you added by its address, or one of the last
eight you heard) by its name, one of your own playlists or routines by
its name (it starts like its Play button, from the first title; the
playlists of a music server follow), or just to play something in Mär to
continue what you listened to last, when that was an audiobook, such an
episode or such a station; after music Siri finds nothing to continue
for now. The app answers in the background and
comes to the front only to say that it found nothing. Shuffle, repeat
and a place in the queue do not apply; a title plays from where you
stand. Your audiobooks also appear in the search of the device
(Spotlight) once the library has loaded, and leave it when you sign
out or sign in to another Audiobookshelf server; the shows you follow by their feed appear there too. A book or a
show under a new name carries it there once the library or the show is
loaded again, and a show that also stands on your Audiobookshelf server
follows the Podcasts tab. Episodes of
an Audiobookshelf server and music follow.
Shortcuts you made with a book keep working. Siri on iOS 26 and
earlier is unchanged.

**Routines: a playlist that picks today's episodes.** On the page of a
show you follow by its feed (not a show of an Audiobookshelf server),
Add to Routine puts a rule into one of your playlists:
the newest episode, or the next one, two or three from where you stand.
When the list plays, each rule becomes the episodes it picks at that
moment, in its place among the other titles, and its line on the list's
page says what it will play or why nothing, in full on as many lines
as the reason needs. A list with a rule is a routine: it stands on
Start in its own row after Keep Listening, and no longer among the
playlists of the Music tab. A list holds one rule per show. Offline a
routine plays only downloaded episodes, so after adding, the app
offers to download new episodes of that show automatically. Siri and
Shortcuts can start a routine by its name: the app opens and the
routine plays, or says why it cannot. The page of a routine says in its
footer what a routine does. Shuffle on a routine resumes an episode a
rule picked when it comes first, as Play does. Automatic downloads now
judge an episode heard or begun the way routines and the episode rows
do, also from its copy on an Audiobookshelf server, so they fetch the
episodes a routine will pick.

**A playlist with one cover shows that cover.** It fills the whole
square on the card and the page, for your own and for server playlists;
with two or three covers the mosaic stays as it was.

**The shuffle corner of a playlist card says why nothing plays.** When
the list has no tracks, its songs could not be loaded or are not
available offline, the card says so as the Shuffle button on the page
does. A music server song the server answers without a cover is asked
once a session instead of each time a list shows it; leaving the page,
a lost connection or a busy or failing server does not count as such
an answer, only a server that says the song is not there. Right after
the app starts a downloaded song keeps its cover.

**Continue Listening on the lock screen.** The widget comes in a wide
form with the title, the time left and a bar, and a round one with the
progress as a ring. The wide widget's play button, the whole round
widget and a new control for Control Center continue the last played
title without opening the app; a tap beside the wide widget's button
opens the app and resumes. When there is nothing to continue, the app
comes to the front and says so (from iOS 26 on; before, the tap does
nothing). On a device that has not played anything yet, Siri, the quick
action, the widget and its link now say "Nothing to continue yet."
instead of "Audiobook could not be loaded.", with the info symbol
instead of the warning triangle. When the last played title is gone,
they say "The last thing you played is no longer available.", and when
Siri or a widget row names a title that is gone, "This title is no
longer available.". Right
after the app starts, these and Siri's "Continue Listening" also find a
last played song or Jellyfin title, which the app then asks its server
for, the way it restores the mini player.

**Continue Listening, large and by source.** The Continue Listening
widget now also comes in large, and large and medium show a row per
title. Large shows the newest title of each source, audiobooks, podcasts,
music and radio, each switched on or off under Edit Widget; medium shows
the two titles heard last, or the newest of two sources you choose. The
rows are what the start page shows under Continue and Listen Again, so
titles from your other devices appear too once the start page has
loaded. A tap on a row opens that title, its play button continues it
without opening the app. Each row carries the mark of its kind before
its title, the same as in the app's mixed rows, and VoiceOver names
the kind with the row. At the largest text sizes the large widget
keeps all four rows, each in full; the medium one shows one. Without
rows the widget shows the last title, as before. An album nobody
started shows its name and the artist under it, also at the largest
text sizes, without an empty bar or its whole length as time left.
Signing out of the Audiobookshelf server also forgets the widget's
last title when it came from that server; a station, an RSS episode or
a catalogue title stays. A title of that server still playing stops at
the sign out, also when the app goes on without a server, so it does
not come back into the widget; a sentence that it could not be loaded
goes with it. Signing in to another Audiobookshelf server through Sign
In Again forgets them the same way; signing in again to the same
server keeps them. A new address for your Jellyfin or Subsonic server
takes that server's titles out of the widget's rows, and its last
title when it was one of them; a title of that server still playing
stops first. The other rows and a playing station stay, and saving the
same address keeps everything.

**Descriptions read the same every time.** A book, show or episode
description that writes a character in its escaped form (such as
"&amp;lt;") now shows it the same way on every start; before, it showed
as "<" on some starts and as "&lt;" on others.

**Play is no longer lost while the app restores a title.** When the app
was just bringing back the last title on its own, a play for that same
title (a tap, the widget's button) was swallowed; it now plays.

**A paused radio station no longer looks finished in the widget.** The
home screen widget showed it with a full bar and no time left; it now
says "Live".

**Stations whose own page turns the app away get their logo.** When a
station's web page refuses the request or no longer exists, the app now
takes the icon the front page of the same site shows, as for bigFM's
stations. If that fails too, the station keeps its letters and is asked
again later. A site that asks for a pause or fails is not asked again
for its front page.

**Classical on the Browse page opens the classical records.** The
heading of the Classical row opened a music page without any classical
row; it now opens the shelf Classical (78s), where its tiles come from.

**The statistics page shows no listening time it cannot assign.** When
the device cannot read which part of its listening belongs to the
account, the page says so and shows nothing of this device from the
first look on, instead of the whole device's time until the next second
was counted.

**A device set up from another device's backup from now on counts as
its own.** Each device keeps the name it syncs its listening statistics
under on the device itself only. A phone restored from another phone's
backup from now on no longer takes over that phone's name, so the two
do not write into the same totals. Two devices that already share a
name are told apart: the one that sees the other's listening arrive
under the shared name takes a name of its own from its next start. When the app starts in the background
after a restart, before you first unlock the device, it no longer
counts as a new device in your statistics on your other devices, and
sends its listening, what it plays and its other sync data under its
own name once you unlock.

**Listening statistics come back after you reinstall the app.** A
device that starts with no statistics of its own waits until iCloud or
your sync server has delivered what it held, takes its own totals from
before back, and only then sends its totals again, instead of
replacing the earlier ones with an empty start. If it moves between
iCloud and your sync server soon after, a day both of them hold counts
once, not twice.

**A device that used two Audiobookshelf servers tidies up again.** Since
3.5.1 such a device kept the speed, position and other per-book data of
every book that left a server, for good, so that nothing of the other
server was lost. Now each server's full load removes only the data of
its own books that are gone; books of the other server, and books no
load has listed since this update, stay.

**A soft top edge in the settings and every sheet.** The settings, the
pages opened in them and the app's other sheets (queue, bookmarks,
chapters, lyrics, sign in) fade their content softly under the top bar
like the tabs; before, they showed a hard milky band. On the settings
page itself the band is gone entirely, in one column and in two.

## v3.5.1 (Build 58)

**A download from a server that stopped answering ends instead of
loading for days.** When a server gives none of your downloads a single
byte for two minutes while the app is open and online, they end with
"The server stopped answering" and can be tried again; the next try
continues where the bytes stopped. Downloads waiting behind others at a
server that does answer keep waiting.

**Switching your Audiobookshelf server keeps what you heard offline.**
A position you reached offline and had not sent yet waits for the
server it belongs to: the new server neither receives it nor makes the
app forget it, and it goes out once you are back on the first server.
A full load of the new server no longer clears the positions of the old
one's books.

**Audiobookshelf grids load light covers again.** Grids and rows ask a
cover at 400 pixels wide, a fraction of the original's bytes for a large
podcast cover; a book's page, the full player and the lock screen keep
the unscaled one. A download keeps both, so its grid tile, its page
and the player show a cover offline, also after the app was restarted.

**LibriVox books keep their cover in the player.** The full player and
the lock screen show the same cover a LibriVox book's page shows, the
one from its feed, instead of the 180 pixel image.

**Internet Archive covers are sharper where they are large.** Once a
release's or a book's files have been read, its page or album page,
the full player and the lock screen show the picture its uploader put there, up to
600 kB, instead of the 180 pixel image the archive derives. Grids and
rows keep the small one; offline it stands in.

**Jamendo covers are twice as sharp.** Music from Jamendo comes with
600 pixel covers instead of 300, in grids and rows too, at about three
times the bytes of the small ones. A cover already loaded stays visible
offline until the larger one has come.

**Project Gutenberg covers are sharp where they are large.** A
Gutenberg audiobook's page, the full player and the lock screen show the
scanned cover the site keeps, usually 500 to 1800 pixels wide, instead of
a 200 pixel version. Grids and rows keep the small cover, which loads a
fraction of the bytes. A work without a scan keeps the small cover, and
offline the small one stands in.

**Shuffle on a music server says when it cannot start, and why.** If the
songs of an album or playlist on your music server cannot be loaded,
Shuffle now says so in the mini player instead of doing nothing: that
the tracks could not be loaded, that they are not available offline, or
that there are no tracks, as the album page says it.

**Shuffle on an Internet Archive album keeps its song list offline.**
When the album's songs were already listed in this session, a long-press
Shuffle without a connection shuffles that list instead of taking the
album as one title; without a connection only downloaded songs play. The
album is asked once instead of twice.

## v3.5 (Build 57)

**The Jamendo page no longer closes the app.** Opening Music (Jamendo)
from Browse could end the app a few seconds later, on every device. The
genre rows of the page now load one after the other, each row shows as
soon as it has arrived, and the app stays. When Jamendo answers without
any tracks, the page asks once more; if it stays empty, it says so and
offers Retry instead of standing silently empty.

**The Browse page names each area once on a wide screen.** When the
lanes stand in two columns, as on an iPad, an area that runs on into the
second column no longer shows its title above both.

**Audiobook covers are sharp.** Covers from an Audiobookshelf server
now come at the size the server keeps them, instead of 400 pixels wide,
so the book page, the full player and the lock screen show them crisp.
Covers load once more after the update; until the sharp one has come,
a downloaded book shows its earlier cover, also offline.

**Shuffle on an Internet Archive album always does something.** If the
album's list of songs cannot be loaded when you long-press its tile and
pick Shuffle, the album now starts as a whole instead of nothing
happening. Without a connection the mini player says that it cannot be
reached.

**The empty album page speaks German in every build.** The sentence an
album page shows when its source names no track keeps its German
translation however the app is built; until now it held only while a
leftover catalog entry was built along.

## v3.5 (Build 56)

**The Browse page shows what each catalog holds.** Behind the Browse
arrow, on Start and in every tab, each catalog now stands as a row of
covers with its arrow onto its own page, instead of a plain list of
links. On a wide screen such as the open iPhone Duo the rows stand in
two columns, one on each side of the fold. The page asks all its
catalogs at once, and each row appears as soon as its catalog answers,
instead of waiting for the ones before it.

**Play something at random shows that it is working.** On a catalog
page, the menu shows a spinner while the random pick waits for its
catalog, which for Project Gutenberg can take half a minute. Leaving
the page cancels the pick, and nothing starts afterwards. Where the
app has no Jamendo key, a random pick from Jamendo now says so and
where to enter your own, instead of saying it found nothing.

**A catalog title without a name says Untitled.** Some recordings in
the open catalogs carry no title of their own, or only their internal
code, which then showed as the title in the player, the bar, on the
tile and on the page. They now show as Untitled.

**One menu for albums and playlists.** A long press on an album or a
playlist, from your server or from an open catalog, offers Play, Play
Next, Play Last, Shuffle, Add to Playlist and Details, in the same
order everywhere. Before, each kind of tile offered a different part
of these.

**The card of a playlist on your devices shows its covers.** The card
could stay a plain colour while the playlist's page showed the mosaic,
when the card was drawn before your music server answered. Card and
page now take the mosaic from the same place, and the card fills in as
soon as the server answers.

**Covers for songs from your music server on a playlist on your devices.**
A playlist on your devices made of songs from a server such as gonic
showed a plain colour on its card and no covers on its page, because
such a server names a song's cover only when asked about the song.
Card and page now ask for the covers they lack and show the mosaic.

**Kind marks only where a row mixes kinds.** The Browse row of a tab
holds one kind (music, books or shows) and no longer marks each tile
with it; on Start the marks stay while the row mixes kinds.

**A station logo stands off its card.** A logo that sits inside its
card, like Oe1's red diamond, stood on a ground of its own red and
nearly vanished. The card now takes the logo's colour darkened, so the
logo stands out.

**Shuffle on a music area plays songs.** A drawn netlabel album started
as one long title. Now each drawn album plays song by song, as from its
own page: Up Next lists the songs, and next and previous step from song
to song. A title of one song stays that song.

**A song played on its own shows its cover.** On a gonic server a single
song, a song in the queue and a song in a device playlist showed no
cover, because the server knows no cover under the song's own id. The
app now asks the cover the server names for the song. A downloaded
song keeps its old cover until the new one has arrived.

**The list of all songs shows each song's cover on gonic.** The Songs
page in the Music tab showed no covers on a gonic server. The kept list
now holds the cover the server names for each song. A list kept before
this update shows its songs without covers until it is loaded whole
again, at the latest after seven days.

**Album rows name a song's artist where it differs.** On a sampler or a
"Various Artists" album each row names the artist of its song below
the title; an album of one artist shows only number and title, as
before.

**A netlabel album from shuffle plays as music.** It played like a
book, with parts, thirty second skips and "book ends". Now its songs
play in order with the music controls, as on its own page, and that
page shows Pause while its album plays.

**Playlist rows show the song.** Every row of a playlist, on the server
and on the device, shows the song's small cover, its title and its
artist below. The song that plays is marked in album and playlist rows
by small moving bars in place of its number or cover; they stand still
while paused.

**A song from a playlist or an album shows itself in the player.** The
mini player, the full player, the lock screen and CarPlay show the
artist of the song that plays and the time left in that song, not in
the whole playlist. A song from a playlist brings its own cover; songs
of an album keep the album's. A netlabel album names the song that
plays and the performer each file states, as a music server does.
Audiobooks and podcasts are unchanged.

**Station logos with empty corners keep the card's shape.** A logo like
Oe1's red diamond on a transparent ground ran to the edge of its card,
so the card lost its rounded corners and the tile its frame. Such a
logo now sits inside the card on its ground, like every other station.

**Every station page lists its streams.** The page showed its streams
only when a station had two or more, so a station with one stream left
the right column of the open iPhone Duo empty. Now every station lists
each stream with format, bitrate and the server it comes from, as far
as known, beside its country, languages and tags; with several streams
the rows still choose the one the next play takes.

**Catalog introductions say only what is true.** The Netlabels page
claimed each tile shows its licence, and Old Time Radio that tiles show
deviations; tiles carry no rights since the notice moved to the top.
Netlabels now reads "Netlabel releases under Creative Commons licences,
from the Internet Archive.", Old Time Radio says a title's page names
its licence where it has one. On the open iPhone Duo the introduction
and the rights notice stay left of the fold.

**Every catalog page can play something at random.** Like Netlabels,
the pages of Old Records, Jamendo, Old Time Radio, LibriVox, the
Internet Archive audiobooks and Project Gutenberg carry "Play something
at random" in their actions menu. Music plays as tracks; an audiobook
catalog starts one book.

**Details opens the title's page.** "Details" on a catalog tile used to
float a small sheet with "Done" and no cover. It now opens the same page
as a tap on an album: a song its release, an album its album page, a
reading its book page. Pages of Jamendo titles name the provider and
link to the source.

**Shuffle on Netlabels plays.** Most taps found nothing or failed with
"Something went wrong": the draw asked for pages archive.org does not
hand out, and many netlabel releases carry only a 320 kbps MP3, which
the app did not take. The draw now stays in reach, those releases
play, and a shuffle that starts nothing says why.

**Empty pages say their whole heading.** In a narrow column, such as one
side of the open iPhone Duo, the heading of an empty or failed page
(“Couldn't load tracks” on a playlist) ended in dots. It now wraps onto
a second line, on every empty page of the app.

**An empty playlist reads as empty.** A playlist without songs says
“This playlist has no tracks yet.” without a retry; “Couldn't load
tracks” stands only when loading failed.

**The medium Up Next widget shows covers.** Each entry carries its
cover small beside its title, like a list row in the app; the small
widget stays text.

**The medium Continue Listening widget keeps the title clear of the
placeholder.** Without a cover the placeholder's mark stands at the
right and the text beside it; real covers look as before.

**Each tab browses its own kind.** Audiobooks, Music and Podcasts carry
their part of the Browse page. Without a server for that kind, its
catalog rows stand under your own titles, headed "From Open Catalogs";
with a server they fold into one Browse row below your library, whose
arrow opens the Browse page for that kind only. The feeds of public
broadcasters and independent studios now stand with the podcasts.

**The hint above a tab says why it shows the last known state.**
Without a network it still says "Offline"; with a network and a server
that does not answer it now says "Server unreachable".

**An error that stops playback no longer covers every page.** When a
station could not be reached or a title could not play, its message
stood as a pill over every page until something else played. Now the
pill shows briefly like any other message; after that the mini player
says it on its second line, for example "not reachable" in place of the
time, until playback starts again or another title takes over. A tap on
the pill and Settings still open all messages.

**One menu for a page's actions, its states in view.** Album, playlist,
show and episode keep their actions in the menu at the top right:
download, favorite, rename, the show's settings. What they change stays
visible under the title without a button of its own: a filled heart for
a favorite, a grey arrow once downloaded, the progress while it loads.

**The settings on the iPhone Duo.** Beside the side column the settings
fill the window, folded and open alike; where the page is wide enough
their sections stand in two columns.

**One button where there were two on the iPhone Duo.** With the tabs at
the side, the settings button lay over the back button of every page
you opened. The settings button now stands at the top of the side
column only on a tab's first page; a page you open shows the back
button there alone.

**The side column turns dark on a dark page.** On the iPhone Duo the
tabs, the search and the settings button take a dark glass with light
symbols where the page beneath is dark, as the system's own status
symbols do.

**The folded iPhone Duo stays upright.** Folded on its side there was no
room for the side column and the camera sat in the content; the app now
keeps the folded Duo upright. Open, on the iPhone and on the iPad
nothing changes.

**The full player uses the side column on the iPhone Duo.** Queue,
bookmarks, drive mode, mark as finished and add to playlist stand in
the side column as the system's buttons, and cover, title and controls
stand in the middle of the free area beside it. The player still fills
the whole screen and closes with a swipe down.

**The search keeps the side column.** On the iPhone Duo the search's
sections stand in the side column with the tabs' symbols, and the close
button takes the place of the search button; the search field stays
at the bottom.

**What you hear stays with your account.** When switching accounts
could not finish at once and you switched again, a title heard in
between could land in the history of the third account. Now it waits
for the account it was heard under.

**Detail pages divide at the fold.** On the open iPhone Duo the book
page, a show, an album, a playlist and an artist show two columns, the
left one ending before the fold and the right one beginning after it;
on an iPad on its side they divide in the middle. On a short screen
the book's cover grows only as large as leaves the title and the play
button above the playback bar, and the two buttons below stand one
under the other where they would not fit side by side.

**The side column takes the size of the back button.** On the iPhone
Duo the tabs, the search, the settings button and the playback bar
beside them now share the size of the system's back button.

**Each part says its time once.** In a book from one file with gaps in
its chapters, the parts are named by their start, "from 15:00", and the
list showed "15:00" again below. Now the time stands once.

**A book page says when you last listened, as its card does.** The page
read the server's date alone; a book heard offline or on this device
showed an older day there than on its card. Now both say the same, and
"Playing now" while it plays.

**The title in the full player opens its book.** A tap on the title of a
book that the library list had not loaded yet led to an empty white
page. Now the book page opens, and a book nobody knows says so.

**Cards open again on the iPhone Duo.** With the tabs at the side, an
invisible layer lay over the page, and no card, tile or Details button
beneath it reacted to a tap. Now every card opens its page.

**A book in two columns on a wide screen.** On the open iPhone Duo and
on an iPad on its side, a book page shows the cover, the facts, the
buttons and the description on the left and the chapters as a list on
the right. Folded and on the iPhone the page stays as it was.

**The full player reaches every corner.** On a screen with square
corners, the hinge side of the folded iPhone Duo or an iPad, the light
page behind no longer shows beside the player's rounded corners.

**On the folded iPhone Duo the tabs stand at the side.** Where the
system stands its own bars upright, the tabs and the search stand
upright under the clock, as the system's bars do, and the bottom keeps
only what is playing.

**The book page fits its window.** On the iPhone Duo, folded or open,
and in a window that shares the screen, the cover at the top of a book
takes the width of the window, and on its side the page shows the large
cover where it fits.

**Diagnostics stay with the developers.** The Diagnostics page, the sync
history with its runs and counters, the progress diagnosis on book pages
and in a show's settings, and the device measurements are no longer part
of the app you install. Reload Catalog Data, which clears only derived
caches, is back under Storage in the settings.

**The mini player stays through a title change.** When one song ends and
the next one starts, the mini player keeps showing the old one until the
new one is ready; before, it left the screen for up to a second. A title
that cannot start no longer ends a shuffle or an album: the app says
which one it skipped and plays the next, after three in a row it stops.

**The Continue Listening widget shows its cover to the edge.** In both
sizes the cover fills the whole widget, with title, author, time left and
progress over it at the bottom; before, the medium widget showed a small
cover beside the text, and the small one left a dark strip on some
devices.

**The lock and the offline mark no longer cover each other.** An episode
of a premium feed that is not downloaded while you are offline shows both
marks at the top right of its tile, the lock above; before, the offline
mark lay over the lock. The marks grow with the text up to the first
accessibility size, and where a tile still has room for one mark only,
it shows that the episode is not available offline.

**One tone for the marks on episode, catalog and recommendation tiles.**
The kind of a tile in a mixed row now stands first in the column of marks
at the top right instead of at the top left. Every mark and every corner
button on these tiles (kind, lock, offline, play, subscribe, import) is a
white symbol on the same soft disc, the tone of the Details pill over a
dark shade deep enough to read on light covers; before, they used three
different darks, and subscribe was a green check or an orange plus.

**A single tile takes the whole row.** When a deck of tiles ends with
one tile alone in its row, like Local Files on the Audiobooks tab, that
tile now spans the full width instead of standing in half of it.

**Book covers carry their marks in one column.** At the top right of a
book cover stand, one under the other, its kind in a mixed row, whether
it is downloaded, failed to download or not available offline, and
whether it is finished; before, the download state stood at the bottom
left, and a finished book hid that it is not available offline. The
downloaded arrow and the finished check sit on the same disc as the other
marks, everywhere the downloaded arrow appears. A failed download keeps
its accent colour.

**Continue Listening cards show states at the top, controls at the
bottom.** On the book and episode cards, downloaded and not available
offline now stand with the kind and the lock at the top right of the
cover; the bottom right only holds the ring while a download runs. The
Details pill, the ring and the shuffle button wear the same tone as the
marks, the pill's fill over a dark shade.

**Show tiles carry their marks in the same column.** On the podcast show
tiles, the lock, not available offline and the number of episodes stand
at the top right, one under the other; before, the offline mark stood at
the top left and the lock at the bottom right. The number keeps its red.
The Pinchflat mark stays at the bottom left, on the same disc as the
other marks.

**Albums, playlists and stations follow.** Album tiles, the playlist
card and station tiles carry their kind in a mixed row, not available
offline, downloaded and the favourite star in the same column at the top
right; before, the kind and the star stood at the top left. The play
button of a station sits on the same disc as the other marks. No tile
carries a mark at the top left any more.

**The music servers' note says what happens.** Under Settings, the note
below the music servers said that with both on only Subsonic is used.
With both on, the Music tab asks both servers and plays each title from
its own, and the note now says so.

**Drive mode writes minutes like the rest of the app.** Below an hour,
the running time and the time left in drive mode read "12 min", in German
"12 Min."; before, German showed the untranslated "12 min". From an hour
on, drive mode keeps its clock form "1:05 h", quicker to read in the car.

**Details with the symbol behind the word.** The Details pill on the
Continue Listening, episode, playlist and station cards reads "Details ⓘ"
now, the info symbol behind the word.

**A soft top edge on every page.** Pages opened from a tab (a full row,
an album, a show, a catalogue page) fade their content softly under the
top bar like the tab itself; before, they showed a hard milky band.

**Full pages fill their columns.** The pages behind Continue Listening,
Recently Added and Listen Again lay their tiles out in as many columns
as fit, each tile as wide as its column; before, every tile stood at a
fixed width with room on both sides.

**Today carries its date in the statistics.** The day labels under the
bars of the last 14 days count back from today, so today's bar always
shows its date; before, they counted from the oldest day and today's bar
had none.

**The listening history at the end of every tab.** Music and Audiobooks
show their Listening History as the last row of the tab, like Podcasts;
the tiles in the music deck and in the audiobook deck with a server are
gone. All three tabs share this one row, with the same clock symbol.

**A download keeps a track it cannot read.** When a finished download
holds a track whose first bytes cannot be read, the track keeps its name
and place and stays on the device; before, it counted as not audio and
the cleanup after the download deleted it. A file that is not audio is
still removed.

**A download that goes round in circles ends.** When a server states a
length and closes the connection early, the download started over again
and again for up to seven days without a word. After the third run that
ends at the same byte it now fails with "A track arrived incomplete",
and you can start it again. Music downloads from a Subsonic server are
held to the song's size too, when the server sends the original file:
a song that arrives shorter is not kept as finished.

**A second library keeps the first one's places.** With two audiobook
libraries on one Audiobookshelf server, loading the second one removed
the saved positions, speeds, jump backs and offline bookmarks of every
book in the first. The cleanup now runs only when the server has one
audiobook library.

**Catalogue rows share their titles evenly.** On a free catalogue's
page each title still stands once, but a title two rows hold now goes
to the shorter row instead of always the first, so later shelves no
longer shrink. Popular gives way to the shelves and fills its row from
the deeper titles it already has; nothing more is fetched.

## v3.5 (Build 55)

**Less work while you listen.** With iCloud or a Mär sync service, what
the app knows of the listening positions on your other devices now lives
in its database, one row per title, instead of one large block in the
settings. While a book or episode plays, each save writes only what
changed; with 22,000 titles a save takes about a quarter of the time on
the main thread it took before. Your choices, Mär playlists and listening
statistics travelling through iCloud are kept the same way, with a Mär
sync service the choices and playlists too, and changing a choice writes
only the moment of that choice instead of the moments of all of them.
After the update the app fetches the listening positions, choices and
playlists once from the start, and with iCloud also the statistics.

## v3.4 (Build 54)

**Drive mode keeps time.** In drive mode the progress bar and the
remaining time move while a book or episode plays, and a station shows
its running time; before, they stood still until something else changed
on the page.

**The widget keeps running past an hour.** While a book or episode plays,
the Continue Listening widget shows the right place minute by minute also
after the first hour; before, it stood at the place it had reached after
sixty minutes until the playback changed.

**A handed over podcast stays handed over.** When a podcast you
subscribed to on this device while Audiobookshelf could not be read turns
out to be on your Audiobookshelf server, its listening states go there and
the subscription here goes, now also when it was your only one; before,
it came back here after the next start, next to the one on the server.

**Air dates show their own day.** The date of an episode on an archive
series page is the day it aired everywhere; west of UTC it showed the day
before.

**Back from an author leads into the search.** An author, a series or the
authors, series or genres of your library opened from the search open
their page as before; going back now returns to the search with your
query and its results, also after opening a book from that page. Before,
back led to the start page and the search was gone.

**Covers use less memory.** Large covers are brought to their display size
before the app holds them, two at a time; while scrolling through covers
nobody has loaded before, the last ones may appear a moment later than
before. A cover whose tile has left the screen is no longer loaded for it.

**Retry looks the same.** The places that ask again after something
could not load now show the same Retry pill: the catalog and archive
pages, the shelves of the music library, the line that says the genres
could not be loaded, the library section in Audiobooks, the search, and
the page of an album or playlist whose tracks did not load. The pages for
offline, for no tracks, for an empty music list, for no music server on
this device and for a failed import show the same pill. One row keeps
its own button: a podcast that could not be followed shows Retry as a
button like the Sign in and Enter new link buttons it stands among.
Sentences no longer ask you to tap them; the pill stands beside them.
The one exception is the note at the player after a failed load, which
still says to tap play, because the play button is what tries again. In
English the button says Retry everywhere.

**An empty playlist's symbol grows with its cover.** On the page of a
server playlist without covers, the symbol takes its size from the cover,
like the placeholders of radio stations and books. On the card it stays
as before.

**Music servers keep their own spelling.** With two music servers, the
source label on albums writes a known server the way its project does,
for example gonic or LMS, and the add sheet uses the same names. Koel is
now named too.

**No server named that is not there.** Without a music server set up, the
add sheet says only that the entries fit into a Mär playlist, and the
footer of a Mär playlist page speaks of music from a server you add
instead of your server's music.

**An incomplete download no longer passes for a finished one.** When a
track of an Audiobookshelf book or podcast arrives with fewer bytes than
the server names for it, the download says it failed instead of keeping
the shorter file. A track that is already stored too short is fetched
again and plays from the server until then, so no part of it is skipped.
Without a connection the stored file stays and playback stops at that
track with the note that the download is unreadable and plays from the
server once you are online.

**A full iCloud space is named for playlists and choices too.** When your
playlists or your choices such as sort orders no longer fit into the
shared iCloud space, the sync history says so with the numbers and the
iCloud switch shows the orange line, as it already did for listening
progress and statistics. Before, iCloud refused these writes without a
word.

**TestFlight: the Measurements page shows more.** Each day also names the
time spent playing in the background, the data sent and received over
Wi-Fi and cellular, what was written to disk, the time the app hung and
how often it was ended, by reason, how long a launch took to its first
frame and a return to the app, and how much of the scrolling hitched.
The app's own measuring points now arrive there with their count and
duration, and each day names the ones that did not arrive, which either
did not run that day or were not kept. A day without a period and
without a number is no longer listed.

## v3.4 (Build 53)

**Listening History for books and music.** The Audiobooks tab and the
Music library now have a Listening History page: the books you finished
and the songs you played, newest first, in one continuous list. A song
counts once half of it or four minutes have played, and playing it again
moves it to the top. Tapping a row opens its book or the album of the
song, also for audiobooks and music from the free catalogs. The history
starts empty with this version and stays on this device.

**Your audiobook library opens through tiles.** With a server, the
Audiobooks tab shows a row of tiles for Series, Authors, Local Files and
Listening History, like the tiles in Music and Search. Series and Authors,
and Genres in Search, open a page with every group and its count, and a
group opens its books. A series page now holds every book of the series, also one whose
series name is written differently. Without a server, Local Files and
Listening History stand as rows on the tab.

**Lists of downloaded titles are called "Downloads".** The tiles, pages
and sections that list what is on this device, and the CarPlay tab, now
say "Downloads". The mark on a cover still says "Downloaded", and so does
the audiobook filter, because it names a state like "Finished".

**Tile titles keep their size.** The category tiles in Audiobooks, Music
and Search no longer shrink a long title: a title of several words takes
a second line, and where a single word does not fit beside the count, the
count moves under the title. At the largest standard text size, every
tile of a row shows its count under the title.

**Country codes on radio genre pages.** The line above the station lists
of a radio genre now shows the countries of your choice as short codes,
such as US, DE, at every text size, and VoiceOver reads the full names.
Before, a long country name was cut off at large text sizes. The country
picker still shows full names.

**A list that could not load says so.** When a server or catalog does not
answer, a page or list now says that it could not load and offers Retry,
instead of showing no results, no playlists or an artist without albums.
This covers the podcast directory search, radio drama charts, the albums
of an artist, regions in Radio, server playlists in the add sheet, further
pages of albums, and the server libraries in Settings. Retry is a small
pill; inside a list, the sentence looks like the empty line beside it, and
at large text sizes Retry stands under the sentence.

**Plain sentences instead of error codes.** Catalog pages no longer show
codes like URLError -1009 or HTTP 429. They say what happened: there is no
network, the source did not answer, the source is busy, the title is no
longer available there, or the answer could not be read. Subscribing on
your server and loading an episode say when the server refused the
request or has no podcast library, and Go to Artist says when the artist
is not on this server.

**An action the server refused is not shown as done.** Renaming or
deleting a playlist and removing a song from it, on the card and on the
page, now tell you when the server did not take it; a refused delete
keeps the page open. The favourite heart of an album changes when you tap
it and goes back if the server refuses. Mark as Finished for a book in the
player now works like on the book page, and a refusal says so there.
Before, these actions could look done when nothing had changed.

**Opening a title that cannot play leaves Up Next alone.** A tap on a
title that is not downloaded while you are offline, or an open whose
details never arrive, no longer empties the rest of the album or playlist
and no longer takes the title out of Up Next. A book page whose details
could not load now says so with Retry, instead of an empty description
and a download button that did nothing.

**Clearer words when adding to a playlist.** The add sheet now calls your
own lists "Mär playlists" and names your music server by its product, for
example Navidrome or Jellyfin, when it explains which entries can only go
into a Mär playlist. An empty playlist card shows its symbol in the middle
of the card instead of half cut off at its lower edge.

**All playback notices in one place.** Tapping the notice pill above the
mini player or in the full player opens a list of recent notices with
their title and time; the same list is in Settings under Notices. Routine
sync notes such as "Progress saved" now only go into that list. A notice
that stopped playback stays until you play again, and when progress
cannot be saved for a reason other than the network, the pill says so
once. In the full player the pill sits in free space and no longer covers
a button; where there is no room, the notice stands as a line under the
controls.

**A stream that stops says it is waiting.** When a radio stream or a
title stops delivering, the pill says "Waiting for the network" after
five seconds, and playback goes on by itself when data comes again.

**A broken download plays from the server.** When a downloaded file is
missing or cannot be read, the title continues from the server at the same
point and the pill says so, while the download is fetched again in the
background. Without a network, playback stops at that file with a note
saying the download is unreadable, instead of skipping ahead into the
next file without a word.

**Subscribing from a tile keeps your episodes.** When subscribing from a
show tile, a show page or a co-listened show does not work, for example
offline, the episodes you heard of that show keep their names and stay
playable, and a note says why the subscription failed. Before, they were
forgotten after such a tap.

**gpodder after switching accounts.** When your subscriptions move to
another account while gpodder is still signed in to the old one, Settings
now shows that gpodder is paused, with the choice to continue with this
account or to disconnect gpodder. Sync Now says the same instead of
"already synced".

**Damaged saved lists are kept aside.** When a stored list such as radio
favourites, your own stations, recent stations, recent searches or known
servers cannot be read, the next change keeps the old value aside and
starts a new list. Before, it was overwritten without a trace.

**Fewer wrong station logos.** Station logos from Wikidata now come only
from an entry for that radio station. Photos and logos of other stations,
clubs or companies that had matched by name are gone.

**Smaller fixes.** A server playlist without a duration shows its number
of songs instead of 0:00. An Internet Archive track listed with a length
like 16:31.09 no longer shows as 16 hours. A request from Shortcuts, a
quick action or a widget that finds no title now says so. A title a source
reports as removed says it is gone instead of offering Retry.

## v3.4 (Build 52)

**Next song works in a shuffled playlist.** With shuffle on, the title
keys in the player, the lock screen, your headphones and CarPlay now go
to the next song of the shuffled list, and the rest of the list keeps
playing after it. Before, the press found nothing to go to.

**A title that could not load plays again on the next tap.** When an
episode, book or song cannot load, for example with almost no signal,
playback now stops with a short note instead of staying silent, and the
next tap on play loads it again where you were. When the network comes
back, it is loaded again by itself, without starting. Before, it played
again only after the app was restarted.

**The player stays on screen between titles.** When one song ends and
the next begins, or you skip to the next title, the full player keeps
showing the title that played until the next one is ready, and then
changes to it. Before, it disappeared for a moment and came up again.

## v3.4 (Build 51)

**Mär Sync carries everything as soon as you sign in.** Your
subscriptions, known servers, choices, playlists, statistics and progress
move to the sync service the moment you sign in, and back to iCloud the
moment you sign out. Before, some of them waited for the next start of
the app.

**Server suggestions stay with their kind.** The address of your Mär
Sync service is no longer offered under the field for a media server,
and media servers are no longer offered under the Mär Sync field.

**Radio genres show their whole name.** The genre tiles in Radio now
look like the genre tiles in Search and Music. A long name first shrinks
a little and is shortened only where that is not enough; the Search tile
for audiobooks is now simply called "Audiobooks", so it fits. With the
largest text sizes, these tiles stand in one column.

**The widgets describe what they show.** In the widget gallery, Up Next
and Continue Listening no longer speak of podcasts or audiobooks only:
both show books, music and episodes.

**"Show again" without a Pinchflat server says so.** A hidden channel
that cannot come back because no Pinchflat server is set up now says
that, instead of claiming the server no longer lists it.

**Larger symbols in the Settings bar.** On smaller iPhones the round
buttons at the top of Settings show their symbols larger, and they grow
with your text size.

**Music says when this device has no server yet.** When Music is on but
the server's address and account are missing on this device, the Music
tab now says so and where to add them, instead of reporting an empty
library.

**Ready for Navidrome 0.64.** Navidrome 0.64 gives songs, playlists and,
in older libraries, albums new ids and no longer answers to the old
ones. Mär reads the version
your server reports and speaks to it in the ids it expects. After your
server's update, Mär moves what it keeps on this device to the new ids,
once: your queue, where you left off, your listening statistics, your
downloads, your playback speeds and your Mär playlists. If one of your
other devices has not been updated yet, syncing with it stays calm and
nothing appears twice.

**How to set up a server, right in the app.** The setup screen and Next
Steps now list every server Mär is tested with, Mär Sync included. Each one
has a short page: what it does, what it needs, what you enter in Mär,
and links to its documentation and its source code. The list stays
after you have connected a server, for when you want to change
something later.

**Playlists are music on the start page too.** A playlist you have
started no longer stands in Continue Listening. Like an album, it
appears in Listen Again and still picks up where you left off.

**Each radio stream once.** A station with several streams lists every
stream address once in its quality choice, in the player and on the
station page, including the stream that is shown, which was missing
from its own list before.

**Each catalog title once.** On the overview of a free catalog, a title
stands only in the first row that has it (Popular, New at LibriVox, the
shelves, the decades). A row with nothing of its own is left out.

**Switching the Mär Sync account pauses playback.** What plays is
recorded under the account you leave, then it pauses. A piece you had
just paused, whose position had not reached the service yet, is
recorded there too.

**A refused mark says why, on the tile too.** When the server refuses
to mark a book as finished from the menu of its cover, the tile now
shows the same sentence as the book page.

**Podcasts deleted on Audiobookshelf go away.** Shows the server no
longer has are removed from Mär, instead of staying because the server
answered "not found" for them.

**The source map reads cleanly at every text size.** The line under
each area and under Mär Sync starts where the title starts, also at the
largest text sizes, where it used to run under the symbol.

**The indent on the Rows page grows with your text.** The switches of a
group stay indented under the group's title, and the indent now grows
with your text size instead of staying fixed.

## v3.3 (Build 50)

**Mär now runs on iOS 18 and later.** iPhones that stay on iOS 18, such
as the iPhone XS, XS Max and XR, can now install Mär.

**"Mark as Played" works in an episode's last minute.** When an episode
or book counts as played because only its last minute or so is left, the
swipe, the menus and the button on its page now offer "Mark as Played":
it moves to the end and on to the next. Before, they offered "Mark as
Unplayed" there and sent the episode back to the beginning. "Mark as
Unplayed" appears once it has truly ended.

**"Next" brings back the song you left with "Back".** As in the Music
app: when "Back" goes to the song you played before, the song you left
waits at the front of Up Next, and "Next" plays it again. Two steps back
come forward again in turn. Books and podcasts are unchanged.

**The track buttons in the player work like your headphones.** For music,
the back and forward buttons and the swipe on the cover now go to the song
before and to Up Next, just as a headphone press does; before, they stopped
at the first and last song of an album. Books and podcasts still turn
chapters. VoiceOver names the buttons for what they do: "Previous track"
and "Next track" for music, chapters otherwise.

**Mär asks archive.org less.** A cover that the Internet Archive
answers with its own placeholder, and a book without a known length,
are remembered across sessions instead of for one, so scrolling past
the same shelves no longer asks the same questions again. And Mär asks
every outside service politely: at most four questions at once,
MusicBrainz at most one a second, Wikidata one after the other, and a
service that says "not now" is left alone for as long as it asks. And
a tile that scrolls past no longer asks at all: a cover, a length or a
logo from the network is fetched only for a tile that stays on screen
for a moment. A cover that a service could not answer right now is
asked again later instead of being written off for the session. And
when Mär plays a stream, it introduces itself by its own name, the same
name it uses for every other request.

**A plus sign arrives as a plus sign.** A user name with a "+" in the
mail address can sign in at Koel and other PHP or Go servers, and a
search for a title with a "+" finds only that title; before, those
servers read the "+" as a space.

## v3.2 (Build 49)

**Play in an episode's last minute resumes there.** An episode this close
to its end counts as played (one minute by default, set per show), and the
Play button in its row and on its page started it over from the beginning
and set its position to zero on every device. It now resumes where it
stands; only a finished episode starts over, as before.

## v3.2 (Build 48)

**You can see which way your devices sync.** In Settings, Sync, iCloud
has its own switch. With a Mär sync service set up it stands off and
locked, with a line that says Mär Sync carries your data and how to switch
back; without one, it is the switch that turns syncing over iCloud on and
off. A locked switch now looks locked everywhere in the app.

**The first screen shows Mär Sync.** The map of your sources now has a
line for Mär Sync below the five areas: it says whether your devices are
connected through it, and a tap leads to its page. The map counts three
areas that need no account. "Start without a server" now stands at the
bottom edge of the first screen, so it is visible without scrolling on
every iPhone and at every text size.

**Your second device knows the Mär Sync address.** When you sign in to
Mär Sync, your other devices that still sync through iCloud offer its
address under the address field, like the addresses of your other
servers. Only the address travels, never the password.

**A paid feed that keeps refusing you says so.** When the server has
refused a podcast feed three times in a row over at least a day, the show
tells you the subscription may have ended or the link is no longer valid,
and its tile carries a warning lock. Your episodes and listening positions
stay. Enter new link takes the new address from your subscription and
carries your positions and downloads over; a feed with a login offers
Sign in instead. The button in Not followed yet is now also called Enter
new link.

**A refused paid show offers its free feed.** If the free feed of the show
is known, because you had it before or an import skipped it, or if the
podcast directory finds it once by the show's title, the show asks whether
to switch. Yes follows the free feed and carries your listening positions
and downloads over; the paid link stays on this device for later. No keeps
the notice. Nothing switches on its own.

**Mär Sync notices a connection that went quiet.** When the network
changes, or the live connection to Mär Sync stops answering while you
listen, Mär opens a new one and fetches what your other devices changed
meanwhile, without waiting for the app to come back to the foreground.
On a network that lets nothing through it tries less and less often.

**With music, a double press on your AirPods plays the next song.** For
music, and for songs from the free catalogues, the lock screen and Control
Center now show next and previous instead of jumping by seconds, like the
Music app. Previous within the first three seconds of a song goes to the
song you heard before it, also across albums; later it goes to the start of
the song. Audiobooks, including those from the free catalogues, and
podcasts keep their jumps.

**Gutenberg audiobooks show their own rights.** Tiles no longer carry a
"Public domain" capsule for the whole source: the recordings state their
rights one by one, and some are copyrighted and freely distributed. A
title's page shows what its record says. The Gutenberg page now also has
a row with every title, so readings without a genre can be found.

**Paid feeds follow on your next device.** A paid feed whose link was
renewed kept sending its old link to your other devices, which then could
not follow it. The old link is now withdrawn when the new one takes over.
Signing in to Mär Sync, or credentials arriving from another device, now
tries every refused feed once more. A feed whose link is refused says
"access refused" instead of asking for a login it does not have, and offers
to paste a new link.

**Almost finished counts as played.** An episode or a book within a minute
of its end now counts as played, so credits and outros no longer leave it
in Continue Listening with "0 min left". Choose the margin (off, 30 s, 1,
2 or 5 min) for all shows and books, for one show in its settings, or for
one book on its page. Your position stays where it is, so the last minute
can still be heard, and servers hear "finished" at the real end as before.
A remaining time under a minute now reads "1 min left".

**Project Gutenberg's audiobooks are indexed on this device.** The
catalogue file ends its lines differently from what the reader expected,
so the whole file read as one line and no Gutenberg collection was ever
kept; every start fetched it again for nothing. The collection now builds
on the first start on Wi-Fi, and an interrupted run continues from what it
already holds instead of fetching it again. A catalogue file that holds no
audiobook is read a second time and then fetched anew, instead of holding
the collection back for good.

**Gutenberg audiobooks play in full, from the collection on this device.**
The Gutenberg shelves and the Gutenberg row in Free Audiobooks now come
from the kept collection, without asking the catalogue service. A reading
in several files plays all of them, and resuming lands in the right file
at the right place; before, only one file of such a reading was known.
The first time you open a title, Mär reads its files and their lengths
once and keeps them. A title with a part whose length cannot be read says
so instead of playing from the wrong place.

**"Load full history" now really shows on a show you are only browsing.**
Build 47 said so, but the button only appeared on shows you follow. The
older episodes stay on the page for your visit; nothing is stored.

**The listening history shows its titles again.** Episodes heard on
another device were written down before their show was known here, and
their titles never followed; they now fill in from your shows without
listening again. An episode that can no longer be found says "Title
unknown" instead of an empty line, and an entry that showed "56 years
ago" shows its date where it can be read, and no date where it cannot.

**An episode published ahead of time shows when it comes out.** Instead of
"in 8 hours" it says "today 09:05" or "tomorrow 09:05", further out the
date with the time. It stays listed and playable.

## v3.2 (Build 47)

**A show keeps all its episodes.** "Keep only latest" is gone: it cut a
show down to its newest episodes on every refresh, including the one you
were listening to, so Continue Listening lost it. A show that was cut gets
back what its feed still carries with the next refresh, and the older
episodes with "Load full history".

**Finished automatic downloads go after a day** instead of a week.
Episodes you downloaded yourself are still never touched.

**Automatic downloads keep as many episodes as you choose.** Keep
downloaded sets 1, 3, 5 or 10 per show or for all shows; for a news show
1 keeps only the newest. Over the number, the episode farthest from where
you listen goes first, never one you have begun or the one in the player.
The direction, Newest episodes or In order, now follows you to your other
devices; whether automatic downloads run and how many they keep stay with
each device.

**"Load full history" works on a show you are only browsing.** The older
episodes stay on the page for your visit and play from there; nothing is
subscribed or stored.

## v3.2 (Build 46)

**Downloads of a hidden library can still be deleted by kind.** Each kind
of download is deleted in its own settings page, and that page is gone
while its library is turned off. Settings, General, Storage now offers the
deletion for such a kind as long as it still holds downloads.

**Music search narrowed to one server no longer says "No matches" too
early.** The line now waits until the search has finished, like the one
for the whole library.

**An open show page follows your other devices.** When another device
changes a show's sort, filter, speed, notifications, new-episode setting
or episode limit, the show page and its settings show the new value right
away, without closing and opening them again.

## v3.2 (Build 45)

**Positions and speeds of music and catalog titles are kept.** Whenever
the audiobook library finished loading, Mär tidied up the settings of
audiobooks that were gone, and it removed the listening positions and
playback speeds of Subsonic, Jellyfin, Jamendo and LibriVox titles along
with them. It now removes only what belongs to an audiobook that is no
longer in the library.

**Mark All as Played and Mark All as Unplayed are quick again.** With many
listening positions on the device, for example after importing a large
library, marking a whole show held the app for several seconds. It now
takes a moment.

**Many listening positions no longer slow the app down.** Mär now keeps
your listening positions in memory and in its own database, instead of
looking each one up again in the app settings. With tens of thousands of
positions, the playback updates and the Home, Music and Statistics pages
no longer copy the whole store each time.

## v3.2 (Build 44)

**Importing a large podcast library no longer stalls on old feeds.** A
feed that does not answer used to hold the import for about a minute
before the next one started. The import now asks four feeds at a time and
moves on after a few seconds of silence. Feeds that did not answer are
listed by name at the end and wait under Not followed yet on the Podcasts
tab, where you can try each again.

**A long import shows where it is, and keeps what it did.** The import
now shows which show it is at, of how many. Your listening progress for a
show is taken over as soon as that show is subscribed, not only at the
very end, so an import that stops halfway keeps it. Running the import
again does not load the shows it already added. If you leave Mär while it
runs and the system pauses it, the import says where it stopped, and
starting it again continues from there. A library with tens of thousands
of listening states no longer freezes the app for minutes while they are
matched.

**Importing from Apple Podcasts keeps your latest progress.** The guide
now starts with quitting Podcasts on your Mac. While Podcasts is open, its
newest listening progress is not yet in the file you copy, so it went
missing from the import.

**Error messages in plain words.** When something fails, the app no longer
shows texts like "The operation couldn't be completed" followed by a type
name and a number. It says what happened, for example that there is no
internet connection, or that something went wrong and you can try again.

**Load full history only where it can work.** With the podcast directory
switched off in your sources, a show's page still offered "Load full
history" and then said no additional episodes were found, without having
asked. The button now appears only when the directory is on.

**A show's sort and filter follow you.** Oldest first or newest first, and
only unplayed episodes, chosen on one show's page, now reach your other
devices like the show's other settings, including what you chose before
this update.

**No more "RSSProvider error 404".** When another device played an older
podcast episode, this device showed that message without you touching
anything, because it had not loaded the episode yet. It now fetches the
episode, so taking over playback works. If an episode really cannot be found, you are told so in
plain words, and only when you tried to play it.

## v3.2 (Build 43)

**Your devices stop sending feed logins back and forth.** With the Mär
sync service, two devices kept sending each other the same private feed
logins many times a second, even when nothing had changed. A device now
sends its logins only when they differ from what already stands for it.

**Search says when a list could not be loaded.** When your music server or
the podcast directory does not answer, the artists, playlists and genre
shows in search now say so, instead of showing an empty page that looked
like there was nothing, and Try Again asks once more.

**Searching the catalog no longer shows a blank page.** On iOS 27, tapping
"Search the catalog" below your library results left the search page
empty. The catalog now appears as it should.

**Download with a long press.** The download arrows are gone from rows,
cards and the album and episode pages, where they read like a state. To
download or delete, press and hold the cover of an album, a playlist, an
audiobook or an episode, or a server playlist card. A download in progress still
shows its ring, and the audiobook page keeps its Save Offline button.

**One clear mark for what is on your device.** Everything you downloaded
now carries the same mark, on tiles, cards, rows and detail pages alike:
white on a dark disc, readable on any cover, never a grey glyph that fades
into the page. It grows with your text size only as far as the cover under
it can carry it.

**Music search can stay on one server.** With two music servers connected,
searching in Music shows a row under the scopes: All, and each server by
its name. Choosing a server keeps only the hits that live on it; the name
tag on each row stays. If that server has nothing, the search says so
instead of jumping to the catalog.

**Changing the sync password asks for the current one in the same place.**
While you set a new password for the Mär sync service, the field for the
password in force moves into that section, above the new one and its
repetition, instead of waiting at the top of the page. At large text sizes
every sign in field shows its name above it, where it used to shrink to a
few unreadable points inside the field.

**Podcast settings for all shows at once.** The Podcasts settings now start
with three values every show follows: whether new episodes appear in New
Episodes, automatic downloads, and how many episodes to keep. A show can
still choose its own, and its settings offer "As for all shows" to go back.
Below the three values you see every show with its own settings and what it
does differently. Changing a value for all shows first tells you which shows
have their own, and lets you overwrite them or leave them; when keeping
fewer episodes would remove some, it says how many. Nothing changes until
you choose something.

**A show's settings open from its episodes too.** Every episode page now
carries the same slider button as its show, and it opens that show's
settings. The sheet is simply called Settings and names the show in its
first row, with cover and title, so a long name is never cut off at large
text sizes.

**Deleting downloads of one kind lives with that kind.** The Audiobooks,
Podcasts and Music settings each end with their storage: how much of that
kind is on the device, and the button that deletes it. General still shows
the sizes of every kind as an overview, and there it only offers to delete
all downloads at once.

**Album pages show how often each song was played.** Instead of a "Your
most played" list above the songs, every song now carries up to three bars
beside its length: three for the songs you play most on that album, fewer
for the ones you play less, none for songs you never played. An EP no
longer shows its songs twice. The bars need play counts from your server;
without them there are none.

**A song from a downloaded album plays offline everywhere.** A song you
added to a Mär playlist is the same song as in its album, but offline the
app only knew the album as downloaded: the song in the playlist counted as
missing and did not play. Now a song that lies on the device as part of a
downloaded album or playlist from the same server plays offline from any
list, and the playlist shows it as downloaded.

**The song list is in order, with one server or two.** With Navidrome and
Jellyfin both connected, the Songs page mixed a sorted list with an
unsorted one, because a Subsonic server cannot sort all its songs. Mär now
loads a Subsonic server's songs once, sorts them on the device and later
only adds what is new, while Jellyfin sorts on the server, by the song's
name and no longer by disc and track number. The page has the
same sort button as the albums: name, artist, recently added, recently
played and most played, across both servers. A line says when the song
list was last complete, and a list that cannot be loaded says why instead
of showing no songs.

**Statistics name what they count.** "Most listened" showed internal keys
for shows you no longer follow and for stations that had dropped out of
"Listen Again". Shows now take their name from everything the app
remembers, including what you listened to while browsing, and stations
from the stations you played most. Where no name is known, the row says
"Unknown Show" or "Unknown Station". The time always sits on the right,
and anything under a minute stays out of the lists instead of showing
"0 min". With the largest text sizes the name takes the whole line and
the time stands below it on the right.

**"In order" continues where you are.** Automatic downloads set to "In
order (from the start)" fetched the first episodes that carried no mark in
the app. Someone who listened to the first hundred episodes elsewhere got
episode one again. They now start after the latest episode you finished or
began, and an episode you skipped on the way is not fetched back. Trying
the newest episode for a moment, or hearing a single special far ahead,
does not move that place: it follows where your run of episodes is. Opening a
show's settings also no longer rewrites them: it moved the cutoff of
"Newest episodes" to the moment you looked. The show's copyable report now
names the download direction this device uses, which is set per device.

**A source that is on no longer gets told it is off.** If you left a source
switched on but turned off the tab it feeds, testing the connection answered
"the switch above is off" about a switch that was on. Whether a source is
live depends on two things at once, its own switch and the area it serves,
and the message named only one of them. It now names the one that actually
holds, and says so plainly when the switch is on and no area is. The same
correction applies to re-admitting a hidden Pinchflat channel.

**A Jellyfin audiobook is an audiobook.** The app decided "music" for
everything that came from Jellyfin, so an audiobook from there behaved like
an album: the headphone buttons changed tracks instead of skipping, the
player offered the music tools, the cover placeholder was a note, and the
player's link to its source opened a music album page. It now reads what
kind of item it is. A Jellyfin audiobook skips like a book, gets the spoken
word tools and the book placeholder, and counts as an audiobook download.
Jellyfin music stays music.

**A sync service older than the app is said, once.** When the Mär sync
service had not been updated yet, the app asked it again at every occasion,
got the same refusal each time, and the settings page said nothing. It now
recognises the older service, stops asking, and the sync page says that the
service is older than the app and that syncing resumes once it is updated.
Coming back to the app, signing in again, or the next start asks once more.

**Sync recovers after a dropped connection.** When the connection to the Mär
sync service broke in the middle of a request, every request after it failed
until the session expired, because the app and the service no longer agreed
on the encrypted session. The app now starts a fresh session after any
interrupted request, so only that one request is lost and the next one
goes through.

**A catalogue that was interrupted continues.** Project Gutenberg's
catalogue arrives in several pieces, and until now they were kept only in
memory: when the app was put away or quit before the last piece, all of it
was gone and the next visit started from nothing, silently. Every piece is
now kept on the device as it arrives, so an interrupted run, an app update in
between included, continues where it stopped. The catalogue runs also start
when the app opens, one after the other and only on Wi-Fi, for every
collection whose source is switched on, so a collection is ready the first
time you open it. Project Gutenberg's catalogue is fetched on the first run
and then once a month, no longer every day.

**Two music servers at once.** With Jellyfin and a Subsonic server such as
Navidrome both connected, the Music tab asks both and mixes their lists. A
genre both servers know appears once. Album tiles, the Continue card, song,
artist and playlist rows, the queue, search and CarPlay carry the server's
name in a small capsule, the name the server reports for itself. Artists,
playlists, lyrics and chapters are asked of the server the item comes from.
If one server fails, the tab names it and still shows the other. A server
playlist only takes songs from its own server: songs from both go to a
playlist on the device, and a new playlist asks on which server it should
live.

**Nextcloud Music signs in with its API key.** A Subsonic server that refuses
the usual token sign-in and offers an API key now gets the key, negotiated
once and remembered for that server. The key only travels over https: over
plain http the app keeps the token and says why a key server cannot be
reached that way, and it follows no redirect to an unencrypted address.
Every other Subsonic server signs in as before.

**Mär Sync has one password, and a way to change it.** Signing in follows the
service's contract version 6: your password stays on the device, and only a
proof worked out from it is sent. The Sync page has a section for a new
password, typed twice, where iOS offers a strong one. A new password needs
at least twelve characters and cannot be the current one. If the operator
of the service gave you a one-time password, signing in opens that section
by itself, and the one-time password is sent once to set your own. The key
for your private feeds comes from your own password alone, stays on this
device and leaves when you sign out. A device whose sign-in ended because
the password changed elsewhere says so. Right after signing in, a device
waits until it has seen the other devices' feed credentials before it
shares its own. The usernames and passwords of private and paid feeds are
now sealed with a key that comes from your account password, the same on
every device you sign in on, so the device code on the Sync page is gone:
there is nothing to copy from one device to another any more.

**Downloaded looks the same everywhere.** A downloaded title shows the filled
arrow in a circle everywhere it is marked, and the checkmark only means
played. Tapping a downloaded album's symbol no longer deletes it: long
press it, or a song row, to delete. VoiceOver says Downloaded and offers the
delete action by name.

**Downloads are deleted by kind.** Settings, General, Storage deletes
audiobook, podcast or music downloads separately, each with its own
question, and "Delete All Downloads" is the last row there. The audiobook
tab no longer deletes everything at once. A download remembers the kind it
was loaded as; older music downloads follow their source when it only
serves music.

**Downloaded albums and playlists open offline.** A downloaded album or
playlist shows its songs from the download when there is no connection and
asks the server once there is one. An album that is not downloaded says it
is not available offline, and an error speaks a sentence, never a technical
name. Playlist cards carry the offline and downloaded marks like every
other tile. An empty answer from the server no longer replaces a downloaded
song list.

**Songs from a music server play from the queue.** A song from Jellyfin or a
Subsonic server plays from the queue even when the app has not listed it
since it started, and an entry that cannot play here says why. A song you finished
starts from the beginning again when the server knows nothing about it. The
large player closes when nothing is left in it, instead of spinning.
Chapters, song titles and lyrics work with both kinds of server, and lyrics
come from the song's own server.

**A show keeps its order and its pictures.** The sort order you choose for a
show stays, also after you subscribe from its page. An episode without its
own image shows the show's, also when PodcastIndex sends an empty one, and
a show whose image moved no longer brings the old one back. Loading a show's
whole history says when it failed instead of reporting no episodes.

**An Audiobookshelf episode knows its show again.** Episodes from an
Audiobookshelf server show the show badge, the link to the show and the
premium lock again.

**Catalogues and sources say what went wrong.** Jamendo's genre shelves say
when they could not be loaded instead of missing without a word. After a
failed catalogue request the app waits ten minutes before asking again on
its own; tapping retry, opening a title and starting playback always ask
right away. A catalogue page offers import only where there is a book to
import. Choosing a library to import from always leads somewhere: one
without a folder, or one that cannot be reached, says so. A Subsonic source
that serves no kind of media says that too. The German text for "This
could not be loaded" was missing and is there now.

**Smaller things.** The large title sits in the bar at the height of the
settings gear on every tab. Home updates when the content of a row changes,
not only its length, and the queue notices a new order. A title without
artwork shows the placeholder of its kind everywhere, including the queue,
catalogue rows, the full player and Drive mode. A running download redraws
only its own cover and controls instead of the whole page. The "With
Downloads" filter of the podcast pages updates as soon as a download
finishes.

## v3.1 (Build 41)

**A music source that is switched off now says so.** Testing a Jellyfin or
Subsonic connection while the source's own switch was off answered "Enter
server, username and password", to people whose server, username and password
were all filled in. Each reason now has its own sentence, and the one you get
is the one that holds: the address, the account, or the switch above them.

**The source list reads cleanly at every text size.** On the external sources
page the line explaining what a source feeds could run into its switch,
depending on the device and the text size. The explanation now belongs to the
switch's own label, so it can never reach into it.

**The big title is back on every tab, and it stays.** Switching between tabs
made the large heading disappear, and once it was gone it never came back,
leaving the top of the page blank. It stands on every tab again, however
often you switch.

**The audiobooks tab is called the same everywhere.** Its button said
"Audiobooks" and the heading above it said "Library", which is also the name
of the mixed search scope that holds books, shows and music together. The
heading now says what the button says. In CarPlay "Library" stays: there it
is the root of everything on offer, and that is what it means.

**Your music tiles are the same six everywhere, and "Downloaded" is one of
them.** The music tab and the search page now show the same entries in the
same order: artists, albums, songs, playlists, genres and what is on the
device. The search page never offered downloads before, and both surfaces
carried a single free Archive shelf, Classical on 78s, as an extra tile,
one shelf out of ten and not the largest. All ten shelves stay where they
belong, one tap away under "Old Records" on the music tab.

**The top edge of a scrolled page looks the way we chose.** The band at the
top of a scrolling list is now declared by the app instead of inherited from
whatever the system happens to default to, and it fades out softly instead of
ending in a hard line under the status bar.

## v3.1 (Build 39)

**A plain http server is reachable wherever it stands, and the plain http
notice says what is really open.** iOS lets the app talk plain http to
private addresses such as your home network, but refused a mesh address or
a public name without a certificate before a byte left the device, for
every server kind, not only the sync service; the app then said "The
service did not answer", though the service was never asked. The app now
declares to iOS that it may use plain http (the media exception it carried
made that declaration void when placed beside it, so it stands alone), the
sign-in and the test button name that refusal by its own sentence should it
ever return, and the notice under a plain http sync address says what is
open on the wire since the sealed session: the first fetch of the service's
key and the reachability check, not your token.

**The sync switch reaches the feed passwords at once, and "Show again"
tells you why a channel stayed hidden.** Turning sync on after the app
started now also starts the carrier of the feed passwords, and turning it
off stops it, like the other six. Re-admitting a hidden Pinchflat channel
now checks that this channel really rejoined the group; if the server no
longer lists it, or the source is off, or the server is away, the channel
stays in the hidden list and the page says which, and a second tap during
a pass does nothing.

**Feed passwords travel over exactly one way.** With a Mär sync service set
up, the passwords of private podcast feeds used to go to the service AND to
Apple's iCloud keychain. Now they take one way: the service when you are
signed in, else the iCloud keychain when sync is on. Signing in rewrites
the passwords this device holds as local items, signing out brings them
back to the iCloud keychain, and flipping the sync switch moves them the
same way. A move never loses a password: the new place is written before
the old one is cleared.

**Your podcast subscriptions say the same thing everywhere.** A device
with a gpodder server used to ignore subscription changes made on your
other devices, so unsubscribing on the iPad left the feed on gpodder and
on the iPhone. Now every device applies the family's changes, and the one
with the server hands them on to gpodder in both directions: unsubscribe
or subscribe anywhere, and gpodder and every device follow. Nothing is
lost on the way: an unsubscribe removes the feed, your listening positions
stay on the device and on the server, and subscribing again finds them.

**Four small corrections.** Re-admitting a hidden Pinchflat channel now
waits for the mirror: if the source is off or the server away, the channel
stays in the hidden list and the page says why, instead of vanishing
without ever joining the group. Recently played stations keep their order
when the lists of two devices merge. A write the sync service refused
while the Mär Sync page is open shows up on the page at once, not after
your next change there. A push for a sync zone you switched off no longer
wakes every other carrier.

**Your listening statistics are never cut on this device.** When the
statistics travelled over iCloud's key-value store, or fell back to it
because the account went away for a while, the app trimmed the per-title
pot on this device to the 500 titles that fit the shared megabyte. The
trim now applies only to what travels; the file on the device keeps every
title.

**The "playing on your other device" line goes away when that device
stops.** The mini player kept showing the other device's title after it
had gone silent (crash, dead zone, app killed) until something else
redrew the bar. The runner now ages the hint itself, so it disappears
within one poll after the claim runs out.

**Subscribing to a show you browsed clears the browsed copy, whichever
address it came under.** A show browsed under a plain `http://` address or
with tracking bits in its link and then subscribed kept a second copy of
its episodes beside the subscription, and on an Audiobookshelf podcast
server the copy was never cleared at all. The rows page now also reads
each row's switch from the stored setting every time instead of from a
snapshot taken when the page opened.

**The Mär Sync page reads the truth after every step, and says "your
devices use iCloud" only when that is so.** After signing out, a runner
that still holds the service until the next start now shows as exactly
that, instead of as iCloud; the line about a write the service refused
belongs to the sign-in it happened under and leaves with it; and the page
reads the service's state again after each sign-in and sign-out instead of
only when it opened.

**The Mär Sync page keeps up with itself.** The device link code appears
the moment you sign in and leaves when you sign out, the feed-credentials
runner starts with the sign-in instead of waiting for the next app start,
the standing of your credentials on the page follows every round of the
runner, and a "the service's key has changed" notice belongs to the address
it came from: typing another address takes it down.

**The Next Steps card no longer sends you to the login form when you are
already signed in.** Its Audiobookshelf row now leads to the source page
with your server's address and the log-out button, exactly as the same
row in the settings does.

**A feed password that could not be saved no longer counts as your newest
one.** When the keychain was locked, a password arriving from another
device was booked with its newer moment even though the write had failed,
and from then on the old password won every comparison. The moment is now
booked only for a write that landed, and a device that cannot read its own
credentials does not adopt anything.

**Your podcast feed credentials now really travel over your Mär sync
service.** The runner that seals them, puts them up and reads the other
devices' blocks was built and shown on the Mär Sync page, but nothing ever
started it: no device put a block up, none read one, and the page showed a
link code that carried nothing. It now starts with the other sync runners
when a service is set up and the sync switch is on.

**When your listening data would not fit into iCloud's shared space, the
app says so before it tries.** The key-value store holds one megabyte for
everything and refuses a write that does not fit without a word; until now
the app learned of it only afterwards, if at all. Now the size is reckoned
before every write of the progress pot and the statistics pot, beside what
the store already holds, and a pot that does not fit is refused out loud:
the orange line at the sync switch and a line in the sync history with the
numbers. Nothing is written half.

**A busy or blocking host no longer counts as "there is none" anywhere.**
One rule now says what a refused answer means, and every place that
remembers a "no" reads it: the cover for a song on the radio and an
artist's portrait are remembered as missing only when the host said so,
not after a rate limit or a block, and the picture of a podcast feed
likewise. The gpodder settings say that the server rejected the login
instead of showing a bare number, and the radio catalog stops asking the
next mirror once the service has asked for a pause.

**A radio station no longer loses its logo for two weeks because a host was
busy.** When the logo chain asked a host and got a refusal (a rate limit, a
block on this network), the answer counted as "this station has no logo"
and was booked for fourteen days. Only a real "not there" is booked now; a
refusal or a server error leaves nothing behind, and the next appearance
asks again.

**A Jellyfin audiobook made of several files reads at the right place on
your other device even after a hiccup.** When the app moved to another file
of such a book, it also wrote the neighbouring files (played, or back at the
start) and booked them as done before it knew whether each write landed. A
neighbour that failed stayed wrong until the track moved again, and the
other device could open the book in the middle of a file already heard. The
neighbours are now booked as done only when every write landed; otherwise
the next write tries them again, and the failure leaves a line in the log.

**A listening position no longer slips past gpodder.** Two small holes in
the push to a gpodder server: a real-time push that failed still blocked
the next one for eight seconds, and a position written while a batch was on
its way could fall between the batch and its bookmark and never be sent. A
failed push now frees the window and leaves a line in the log, and the
bookmark moves to the moment the batch was gathered, so such a position
goes out with the next one.

**The Mär Sync page now says when the service has refused this device's
token.** Until now the page read "signed in" off the keychain while every
sync round had stopped on the refusal, and nothing said so. The page names
it, in orange, and signing in again clears it.

**A listening position written while the previous one was still on its way
to iCloud no longer gets lost.** With the CloudKit carrier, a second write
that landed while the first was being sent could be wiped from the queue as
if it had been sent, or overtaken by the older write and overwritten in the
cloud; the app showed the newer position and your other device never got
it. Writes now go out one after the other, and only what was actually sent
leaves the queue.

**Everything between the app and your sync service now travels sealed, with
or without a certificate.** Until now a service reached over plain http, the
usual case for a self-hosted one on a home network or a mesh, carried your
sign-in token in the clear on every request, and anyone on the same network
could read it and act as you. The app now opens an encrypted session with the
service it holds the key of (see below) and sends every request inside it:
the sign-in with your password, every read and write of your listening
positions, playlists, choices and feed credentials, and the socket that says
something changed. Nobody between your phone and your server reads a byte
of it. A service restart or an hour of silence ends a session; the app opens
a new one by itself and retries, and you never see a sentence about it. Your
service needs contract version 5 for this; older devices keep working in the
clear until the operator turns the plain ways off.

**Your device now remembers your sync service's key, and a changed key is
something you see, not something that just happens.** When you sign in, the
app fetches the service's key first and holds on to it, on this device only:
it is not in your iCloud keychain and it does not move to another device,
because a phone restored from a different phone's backup has not met
anything yet. From then on, a service that offers a
different key stops the sign-in before your password goes anywhere, and the
page shows both fingerprints side by side with the two honest reasons a key
changes (a move to another machine, a restore from backup) and the one
dishonest one. You accept the new key or keep the old one; nothing is sent
until you do. The key this device holds is shown on the page so you can
compare it with what the service prints about itself. A service that has no
key yet, or that is older than this app, says so in words instead of "did not
answer".

**Move your audiobooks to a different library on your server and the shelf
follows.** The app noticed that the library had changed, but it only ever
asked whether a source still serves books, never which library it serves them
out of. Since the answer to that stayed yes, nothing happened: the shelf kept
showing the titles of the old library, and tapping one reached a server that
no longer knew them. A source now says what it is serving from, so the shelf
rebuilds when that moves and stays quiet when it does not.

**A position you listened to offline now reaches the server it belongs to.**
If a book comes from a second source (a Jellyfin library, a Subsonic server
you set to audiobooks) and the app could not send its position right away, the
position was kept and then offered to your main library server, which has
never heard of that book. It either bounced forever or landed in the wrong
place. Each waiting position now goes to the server that owns it, and the
check for "somebody else got further" asks that same server.

**With two music servers set up, the second one's albums and playlists behave
like the first one's.** Until now the app asked which music source this device
uses and then put that question to a title from the other one. A Jellyfin
album under Continue got the plain card instead of its own, its covers stayed
empty, the shuffle button found no songs, its downloads were missing from the
downloaded page, and adding it to a playlist answered "Nothing to add". A
title says in its id where it comes from, and every surface asks it that way
now.

**The usernames and passwords of your private and paid feeds can travel over
your own sync service instead of Apple's keychain.** They are sealed on the
device before they leave it, with a code that never goes anywhere near the
service, so the server carries something it cannot read. Settings, Mär Sync
shows the code once you are signed in: copy it into your password manager and
enter it on your second device. Two sentences stand beside it rather than
behind it, because both are true before you rely on it. A screenshot of the
code goes into iCloud Photos, which is the very route these credentials are
leaving. And if your last device is gone, the credentials are gone with it:
nobody else holds the code, and that is the point of it.

**A song is only remembered as having no lyrics when somebody said so.** The
lyrics cache keeps a no for sixty days, and every way of ending up without
lyrics counted as one: the open lyrics service refusing a series of questions,
or the device simply being offline. A song looked at once in airplane mode
stayed without lyrics for two months. Now only an answer counts as an answer.
And turning the online lookup on takes effect right away: a no written while
it was off was an answer about your server alone, so it no longer stands in
the way of asking the open service.

**Changing a feed password takes effect again.** With syncing on, the password
of a private or paid feed lives in the iCloud keychain. Setting a new one wrote
nothing at all: Mär cleared the old entry only on this device, the entry in the
iCloud keychain survived that, and the write that followed was turned down as a
duplicate. Nothing said so, so the feed kept failing with the old password.
Turning syncing off and setting a password again also left the old entry in the
iCloud keychain, where the person had just asked for the opposite. Both are
fixed, and a write that fails now leaves a line in the log instead of silence.

**Jellyfin and Subsonic tell a refusal from a dead network.** A server of your
own that only answers inside your network refuses a device outside it, and Mär
made two different wrong things of that: for Jellyfin it said the sign-in
failed and to check username and password, which sends you to change a password
that is correct, and at two other doors it said the server could not be reached.
For Subsonic every answer except a rejected sign-in became "cannot reach the
server", so a server that answered with an error of its own looked like a dead
network. Both now say that the server is not reachable from this network, and
any other answer arrives with its HTTP number instead of a guess.

**A title that fails to open no longer becomes the standby on every device.**
Tapping play tells your other devices right away which title you took over,
before it is loaded, so they can stand down without waiting. If the load then
failed, nothing took that back: every device showed a title on standby that
never played, and this device showed the error. The message is withdrawn now,
and the title you really played last is the one that stands again.

**The Mär sync page says what actually carries, not what is set up.** Setting
the service up while the app runs used to be confirmed with "what is set up
here is in use", although every kind of data kept travelling the old way until
the next cold start: the carriers are chosen once, when the app starts. The
page now says "from the next app start" until that has happened, and "in use"
only when it is.

**The Mär sync page says whether syncing is on at all.** You could sign in to
your own service, read "Signed in as", and nothing would travel, because the
one switch that covers every way across devices sits on another page and was
off. The page now names that switch and its state in both cases, and says
where it lives.

**The Mär sync page tells a refusal apart from silence.** Testing the address
of a service that only answers inside your own network said "The service did
not answer", although it had answered, with a refusal. That sentence points at
the service, where the thing to look at is the network, and it cost hours once.
The test button now says the same as signing in does: the service is not
reachable from this network.

## v3.0 (Build 37), TestFlight

### Since Build 36

**Turning every source off asks first.** The one tap on the sources page
wrote eleven switches at once, and there is no collective way back: each
source is turned on again by itself. It now names how many sources it is
about to switch off and waits for a second, deliberate tap, the way
deleting all downloads and emptying the cache already do. A source whose
switch the page cannot show, PodcastIndex without a key of its own, is no
longer part of it either; an OFF nobody could see would have surfaced
weeks later, when a key is entered, with nothing in sight explaining it.

**Listening positions save again after a connection drops mid-write.** If the
connection broke while a write was on its way, the sync service could keep the
half that had arrived. Every device reading that document afterwards could
make nothing of it, kept naming the version it had read last, and the service
kept turning the write down for naming a version that had moved. The result
was a device that saved no listening position at all, for hours, with nothing
on screen to say so. The service now refuses a write that ended early or that
it cannot read back, so a broken half never replaces what is held, and a
device that meets a document it cannot read carries on instead of asking for
that same document forever.

## v3.0 (Build 36), TestFlight

### Since Build 35

**A playlist you make on one device reaches the other one.** When both
devices wrote at nearly the same moment, the service asked the second one to
read what is there, merge it and write again. Mär did that for listening
positions, statistics and settings, but for playlists it only tried again
when that re-read happened to bring something new. If another part of the
app had already picked the change up, no second attempt was made and the
list was gone without a message. Every one of these documents now merges and
writes again after such a refusal, whether or not the re-read finds
something new.

**Settings and radio favourites arrive while both apps are open.** With the
sync service they used to show up only after the app was started again: the
service tells the app about a change through a connection that a while in
the background closes, and nothing opened it again until the next start. The
service now answers the same two occasions the iCloud families already do,
so a sort order or a radio favourite lands on the other device while you
watch.

## v3.0 (Build 35), TestFlight

### Since Build 34

**Statistics, playlists and choices arrive while both apps are open.**
Until now these three reached the other device only at its next cold
start; the podcast positions already arrived on their own. Now every
family listens the way the positions do: when the app comes back to the
front, and when iCloud says that a zone changed. A playlist you make or
change here also sets off by itself right away instead of at the next
start.

**A dead spot no longer rewinds you.** When the connection came back
after a gap, the app could take the server's copy of its own last write
(from up to thirty seconds earlier) for another device's play and jump
back by that much. The check now knows what it wrote and what it still
owes the server, and only a genuinely foreign play moves the position.
The log says what the check saw.

**The mini player says one thing at a time.** Under a song it now shows
the artist and the remaining time instead of repeating the title. And
while another device plays and this one stands by, the bar shows what
plays there in the title line with the device underneath, instead of the
standby title with the hint squeezed below it; the standby title returns
when the other device stops.

## v3.0 (Build 34), TestFlight

### Since Build 33

**A sync service of your own.** Under Settings, Sync, Mär can be pointed
at a Mär sync service you host yourself. Signing in trades the password
for a token the device keeps; the password is not stored. From the next
start, podcast progress, the playback claim (which device is playing),
the listening statistics, your Mär playlists and your choices (sorts,
favorites, stations, searches, subscriptions and the like) travel over
that service instead of iCloud, and the service tells the other device
about a change instead of waiting to be asked. A write the service
refuses is shown on the page with the service's own sentence. Without a
service set up nothing changes.

**Listening statistics travel whole.** The statistics now go through
iCloud's database, one record per device, like the podcast progress
already does, and over your own Mär sync service when one is set up.
Nothing is cut on either way: the shared key-value space used to force
the per-title list to its five hundred longest and let only radio time
travel, now every title keeps its time. That space stays only as the
fallback without an iCloud account and as the reader for a device on an
older build. And days are no longer folded into months after two years
on any way; a day costs a few bytes. Months already folded by an
earlier build stay as they are.

**Playlists travel through iCloud's database too.** Your Mär playlists
now sync as one record per list through iCloud's database, like the
podcast progress and the statistics, instead of the shared key-value
space, and over your own Mär sync service when one is set up. Nothing
changes about the lists themselves; the shared space stays only as the
fallback without an iCloud account and as the reader for a device on an
older build.

**Your choices travel through iCloud's database too.** Sorts, favorites,
stations, searches, subscriptions and the other choices that follow you
between devices now sync as one record per choice through iCloud's
database, like the podcast progress, the statistics and the playlists,
instead of the shared key-value space, and over your own Mär sync service
when one is set up. Nothing changes about the choices themselves; the
shared space stays only as the fallback without an iCloud account and as
the reader for a device on an older build.

**Jellyfin works with the new server version.** Jellyfin 12 turned off
the older ways apps used to identify their requests, and Mär relied on
them, so on a version 12 server signing in still looked fine while
browsing, playing and cover art quietly stopped. Mär now identifies
every request the way version 12 expects, both in the request header for
browsing and in the link the stream and cover art travel on, a form
older Jellyfin servers accept too, so both keep working.

**A Jellyfin audiobook in several files is one book.** Jellyfin 12 lists
every file of an audiobook folder as its own entry, and Mär showed a
three-file book as three books with three positions. The files of one
folder that carry the same album tag are now one book, in track order,
with one position that carries across files, restarts and your other
device. Files with different tags, or without one, stay separate books,
so a folder that holds several single-file books keeps them apart, and
a book that is one file stays exactly as it was.

**Moved documents stay out of your backup.** When a document has been
moved into the database, the copy Mär keeps aside for one more release
no longer travels with every iCloud or computer backup. Nothing is
deleted; the copy leaves with the release after this one.

**A recommendation says which of your shows it came from.** When a
suggestion arrives because it shares a publisher with something you
follow, it now says "From the same publisher as" and names that show,
instead of naming the publisher alone. Where the show behind it is not
known, the older wording stays.

**An album page asks the server the album is from.** With a Subsonic and
a Jellyfin library set up at once, opening a Jellyfin album from the
player asked Subsonic about it: no tracks, no star, no album details.
The page now asks whichever server the album came from. With a single
music library nothing changes.

**A download that cannot even start says so.** Six places fetched a
title's details and then began the download, and every one of them gave
up in silence when the fetch failed: the button did nothing and said
nothing. The failure now shows on the item like any other download
failure. Two of the six also asked the wrong source for the details,
which is what made the fetch fail for titles from another library.

**Imported audio files are no longer offered a download.** They are on
your device already, so there is nothing to fetch. The entry appeared
after the last build stopped offering to delete a download they never
had, and it would have failed anyway. Sources that cannot hand out a
file, the free catalogs and radio among them, no longer offer one
either.

**Unsubscribing with iCloud sync switched off is remembered.** The
unsubscribe took effect on the device, but nothing recorded it for the
other one. Turning the sync back on let the older statement win, and the
show came back. Such an unsubscribe is now kept and said as soon as the
sync runs again. Subscribing to the same show again while the sync is
off still wins, because it is the newer of the two.

**Shows whose feed dates the app could not read are back in the podcasts
tab.** Some feeds write their dates in a form Mär did not read, and every
episode of such a show ended up without a date. The tab sorts by date, so
the show never appeared there while standing in your subscription list
with all its episodes. Three more date forms are read now, including the
one Dublin Core feeds use.

**An import counts feeds without episodes instead of naming one.**
Importing many subscriptions at once showed a message about the last
feed that brought nothing, and said nothing about the others. The import
summary now counts them alongside the other numbers of that run.

**A feed with no episodes says so when you subscribe.** Some feeds are
valid but carry nothing yet. Such a show was added to your subscriptions
and then stayed invisible in the podcasts tab, with no way to find out
why. You now hear it at the moment you subscribe. The subscription still
happens, because the feed may carry episodes tomorrow.

**Unsubscribing removes the show everywhere, whichever way you do it.**
Swiping a show away in the podcast settings, and removing a premium
feed, only ended the RSS half: a copy of the same show on your
Audiobookshelf server stayed active and kept standing in the podcasts
tab, while the settings list said the show was gone. All ways to
unsubscribe now do the same thing.

**Downloading a server podcast episode works from the Continue card and
the episode button.** Both asked your RSS subscriptions for an episode
that lives on your Audiobookshelf server, found nothing, and stopped
without a word. They now ask whichever source the episode actually comes
from. Episodes from RSS feeds were never affected.

**Album downloads and shuffle work on a Jellyfin music library.** On an
album page those two asked your Subsonic server by name, even when
Jellyfin was your music source. Downloading an album handed the wrong
server to the download, and shuffling an album asked a server that did
not know it. Both now ask whichever music source you actually use.
Nothing changes for Subsonic libraries.

**Imported audio files no longer offer to delete a download they never
had.** A book you imported from your own files showed "Delete Download"
in its menu and on its page. Tapping it did nothing at all, and said
nothing either, because there was no download to remove. The entry is
gone for imported files; your files were never at risk, and downloads
you really made are deleted as before.

**Recommendations no longer favour the shows you imported.** A show that
lives both in your subscriptions and on your server counted twice
towards your taste, and that hit exactly the shows that came from an
import or from gpodder, because those are the ones that get mirrored to
the server. Each show now counts once, and it keeps its full listening
time. Switching a source off still does not make Mär forget what you
heard there.

**A private mirror stays out of the public catalog search.** A mirrored
feed was meant to be excluded from what your recommendations are built
from. Once it had been copied to your server, the copy slipped past that
exclusion. It no longer does.

**Switching the server off as a podcast source now switches it off
everywhere.** Its shows kept standing in the podcast tab and kept being
picked to continue with, while CarPlay and the background refresh had
already dropped them. All four ask the same question in the same place
now. Nothing changes if you leave the source on.

**VoiceOver can tell the playlist card's buttons apart again.** The card,
its details pill and its shuffle corner all announced the same name, so
there was no way to say which one you were on. Each control carries its
own name again.

**Shows you hear without following them count towards your
recommendations.** Listening a show through says something about your
taste, so it now lifts its publisher and its topics, at half the weight
of a show you follow and only from the second episode on. It still does
not follow anything: nothing appears in your subscriptions, and nothing
is synced, exported, notified or downloaded because of it. Hidden shows
stay out entirely.

**Search puts the best hit first.** Results used to stand in the order
their source happened to send them. Now a hit that opens the title
comes before one that carries the word somewhere in the middle, a whole
word before a part of one, the title before the author line, and
something you already have or are listening to before a catalog find.
The sections you know stay; the one with the best hit leads. One
mistyped or swapped letter is forgiven, and never at the cost of a hit
that matches exactly.

**Stations you entered by hand are on both devices.** They travel like
your radio favourites now, one statement each, and deleting one removes
it on the other device too. The stream you picked for a station travels
with it.

**Turning on new episode notifications counts on both devices.** The
switch is your choice and travels; the permission belongs to each
device. A device that has not been asked yet asks the first time you
open Podcasts, and a device where you said no to iOS says so under the
switch instead of turning it off for both.

**Positions arrive sooner while both apps are open.** iCloud now tells
the other device that something changed instead of waiting for its next
look. The look itself is unchanged and stays the promise: while a device
plays, it checks every ten seconds, whatever the notification does.

**Your devices are set up the same way.** What you choose now holds on
both devices: skip intervals and speed, light or dark, which tabs,
sources and rows you want, what the app may look up online, and the
podcast behaviour switches. Premium feeds are part of the shared
subscription list by default. What stays with each device is named:
the iCloud switch itself, the cellular warning, drive mode, the sleep
timer, the tab you left open, and what is missing on that device. Switch the iCloud sync off and nothing travels at all.

**Two devices stop passing the same positions back and forth.** A
finished episode of a show you unfollowed left the shared pot to save
room, but the other device, where you still follow that show, wrote it
straight back. In the roomier CloudKit pot nothing is dropped for that
reason any more; the old key-value pot keeps the rule, because there
room really is scarce.

**Playlists say "Mär" instead of "on your devices".** A Mär playlist
travels between your devices, so the old capsule said the wrong thing.
The two worlds are now named the same way everywhere: a Mär playlist
mixes everything and travels; a server playlist holds your server's
music and is seen by every client of that server. Server lists carry no
capsule.

**The progress bar follows the song.** With music the bar spans the song
that plays, with its own elapsed and remaining time, and dragging moves
inside the song, as every music player does. Audiobooks, readings and
podcasts keep the bar over the whole work.

**A tap on the handle closes the full player.** The bar at the top could
only be pulled, and its tap area was a few points high. It now closes on
a tap as well, from the same closing move the pull uses.

**Counters in the sync history say "1 position", not "1 positions".**
Every counter of the history has singular and plural forms now, in
English and German.

**What plays stays first in Continue.** The running title's position is
written every thirty seconds, so a position arriving from the other
device in between looked newer and pushed it down the row. What plays is
now the newest thing there is, and its card says "Playing now" instead
of a relative time that counted up while you listened. The audiobooks
tab and the start page also ask the same question about a title now, so
they can no longer name two different times for it.

**The mini player shows the station's logo.** It asked the station's
favicon alone, so a station whose tile carried its logo showed the plain
radio symbol below. It now asks the same picture the full player does.

**A station logo that stopped loading is decided again.** A stored logo
whose address no longer serves was only re-decided on one of the two
paths. Both paths now count the failure, and after the second one the
chain looks for a new logo. An icon file the system can read is read:
the door tries a second decoder before it gives up.

**Test entries leave your account.** A station from the test harness
("Seed Radio Two") could reach a real account and stand among your own
stations. Such an entry never travels now, is never taken over, and one
still in iCloud is removed from both devices.

**An author in search opens that author's books.** Tapping an author or
a series hit did nothing visible: it opened a level that is only drawn
when the search field is empty. It now opens the same page the books tab
opens, and it finds the books even when the field writes the name the
other way round or names several people at once.

**Light and dark hold in every sheet.** Settings, the next steps card,
the player's panels, the import and every other sheet stayed with the
system appearance while the rest of the app followed your choice. Each
of them is a presentation of its own, and each now carries the same
choice. Drive mode stays dark on purpose.

**Co-listened shows get their own row.** Every show you heard through
without subscribing, within the last sixty days, stands in a row
"Co-listened" on the podcasts tab, the most recently heard first, with
the same tile, capsule and menu as Latest Episodes. The old limit of
ten shows and thirty days is gone; the window is the only limit. The
row writes one log line that says how many shows it holds and why the
others fell out, so an empty row can be read.

**A netlabel album page shows its tracks.** The page read only the
chapter list a server album states; a catalogue release carries its
songs as audio tracks and states no chapters, so the page stayed on
"Loading" although the answer had arrived. It now lists one row per
track, and an answer without any track ends in "No tracks" with Try
Again instead of a spinner. The metadata log line names its path and
how many files the answer carried.

**Play on the other device's episode opens that episode, never its
neighbour.** When the mini player showed "Playing on iPad" and this
device did not yet know that episode (its feed was not refreshed
here), Play started the newest episode it did know, one next to the
right one. Now the tap fetches the show's feed once and opens exactly
the claimed episode at the other device's stand; a twin of the show
under another address counts as the same episode; and an episode this
device still cannot name is said on the bar instead of replaced. The
mirror that follows the other device's pointer takes no neighbour any
more either; only the restore at start may still fall back to a show's
newest episode when the last one left a rotating feed.

## v2.9.1 (Build 33), TestFlight

Build 32 was never uploaded; everything below is new since Build 31.

### Since Build 31

**Listening positions move to iCloud's roomier store.** The positions of
podcasts, catalog works and sideloads now live as one record each in
your private CloudKit database instead of one shared key-value entry,
which had room for about five thousand. The first start folds your
existing positions in once; a device on an older build keeps writing
the old entry and is still heard. Without an iCloud account everything
runs as before, and as long as the cloud refuses the records (a schema
not yet published, a full quota) the old entry stays the pot for every
device and the log says why.

**A takeover reaches a locked device within ten seconds.** While this
device plays, it looks for the other device's play every ten seconds
instead of thirty; the position sync and the heartbeat keep their pace.
Underneath, the listening positions now travel through a carrier with
iCloud's key-value store as the first one, so a roomier store can follow.

**Starting an episode you never opened no longer wipes the other
device's position.** A play start on a device that had no position of
its own wrote an "unplayed" mark into the shared pot and so erased the
stand the other device had just pushed. The play start now only takes
positions in; only a deliberate mark sends one out.

**Pocket Casts import asks for the episodes its listing does not name.**
A listening state whose episode is missing from the show's public listing
(the feed moved hosts, was rebuilt, or is private) used to stay
unplaceable. The import now asks Pocket Casts for that episode alone, up
to three hundred per import, and places the state through the same
ladder as before. The preview says per show how many states this gained;
a refusal ends the asking and the import goes on without it.

**A Booksonic book resumes on your other device.** The playing device
writes its position into the server's own bookmarks, and the other
device starts there, even for a book it never opened. Every write and
every read leaves a log line.

**Pictures pass one door.** Every cover the app shows, colours, stores
or sweeps now goes through a single place. Before, nine files fetched
and decoded covers on their own, each with its own retry. Nothing changes
on screen; the fence keeps it that way. The cover sweep log line now
names how many covers it found and how long it took.

**One list of remembered picture answers.** Podcast channel pictures and
radio logos used to keep separate lists of what was found and what was
not. They now share one list behind the same door, with one rule for how
long an answer counts. Your stored answers move over on first start;
nothing is looked up again that was already known.

**Groundwork for other sync paths.** The "playing on another device"
signal now travels through a carrier with iCloud as the first one, so a
self-hosted sync service can join later. Nothing changes in how the
takeover works today.

**Continue listening follows a takeover sooner.** When another device
starts a book from your server, this device refreshes its stands once
right away and once more fifteen seconds later, so the row catches the
stand the other device pushed after the first look.

**Airsonic Advanced says why a sign-in fails.** An account whose password
is stored in a form the token sign-in cannot use now gets a clear message
instead of a generic error. Mär never sends the password in clear text.

### Please try
- Start the build once: no take-over of your data runs again, and every
  cover you saw on Build 31 is still there (books, podcasts, music, radio,
  lock screen, widget, CarPlay).
- With both devices on the same iCloud account: the log shows the
  positions folding into CloudKit once, and a position heard on one
  device reaches the other within ten seconds while it plays.
- On the iPad, listen to an episode the iPhone never opened, then start
  it on the iPhone within a minute: it starts where the iPad stopped, and
  the iPad keeps its position.
- On the other device, start a book from your server: Continue on this
  device shows it, at the latest after the second refresh a few seconds
  later.
- Radio logos and podcast channel pictures known on Build 31 appear at
  once, without a new lookup.
- Import from Pocket Casts: the preview names per show how many states
  were placed by asking for single episodes.
- Everything from the Build 31 list that was not tried yet.

## v2.9.1 (Build 31), TestFlight

**Your listening data now lives in a database.** Listening positions,
subscriptions with their episodes, the library cache, the listening log
and the statistics move from single documents into one database file on
the device. The first start on this build takes them over once (a few
seconds at most, the log says how many rows); afterwards every change
writes only the rows it touched, so a large podcast library no longer
rewrites everything on each refresh. The old documents stay beside the
database as `.migrated` files. Going back to Build 30 would only restore
the state of that moment; everything heard on 31 stays in the database.

### Since Build 30
- **Available areas are ticked on the next steps card.** Radio, the free
  catalogs and podcasts without a sync server are ready at once, so their
  tick is there from the first start; only an area that still needs a
  server stays open.
- **One sentence about the Pocket Casts password.** The import guide and
  the sign-in sheet show the same line: your email and password go to
  Pocket Casts only and are not stored; nothing runs in the background.
- **No dashes in app text.** Every sentence that used a dash as a joint
  is rebuilt with a full stop, a colon or a comma, in English and German;
  chapter and station subtitles use a middle dot. A fence keeps it so.
- **Catalog albums say why they could not load.** The album page and the
  catalog detail page name the measured reason (a status, a transport
  error) next to Try Again. A cancelled fetch, which happens when a row is
  recomputed under a card, is not a failure any more and asks again the
  next time the page or card appears. Every archive.org metadata fetch
  writes one log line with status, bytes, duration and reason.
- **Sync History stops filling with empty iCloud entries.** A pass that
  only took the other device's heartbeat in wrote an entry every ten
  seconds; now an entry appears only when positions were taken in or
  actually pushed.
- **"Add to Playlist" once per menu.** The catalog track row showed the
  entry twice; a fence keeps every menu at one.
- **Music lives in "Listen Again", never in "Continue".** An album used to
  flip between the two rows as its position travelled. Albums and songs,
  from your server or the free catalogs, now stand in Listen Again with
  or without a position, sorted by the last listening; playing one still
  resumes where you were. Books, podcasts and readings stay in Continue.
  A music playlist in progress keeps its continue card.
- **A playlist changed on two devices becomes one list, not a copy.** An
  entry added here and an entry added there both land in the list; a
  removal travels as a mark per entry, so a removed title does not come
  back from the other device, and adding it again later works. Copies
  named "Copy of …" are no longer created for that; the ones you have can
  be deleted.
- **One playlist row.** Server playlists and the lists on your devices
  share one row, newest change first, with the same card; the device lists
  carry the capsule "On your devices", and the "+" card stands once at the
  end. A device list from before the cover snapshots fills its mosaic when
  it appears.
- **Co-listened shows: capsule beside the show badge, hiding acts at once.**
  On the Latest Episodes page the capsule no longer covers the small show
  cover, and "Don't show this show" removes the show from that page
  without a tab switch.
- **Continue ranks episodes by the moment the card shows.** The row used to
  rank an episode by its local stand while the card named the newer server
  stand, so an episode heard eight minutes ago on the other device could
  sit behind one heard three hours ago.
- **A book the other device plays reaches Continue within seconds.** When
  the other device claims a library book or a server podcast episode, this
  device refreshes its progress from the server once per claimed title
  (and then at most once a minute), so the rows follow without a trip to
  the background and back.
- **Listen Again: recently played stations travel, and every tile has a
  grip.** The stations you played on one device stand in Listen Again on
  the other too, newest first. A long press on a station or a catalog
  title offers "Remove from Listen Again"; the removal travels, so the
  tile does not return from the other device, and the position of a
  catalog title stays.
- **The music library as tiles.** Artists, Albums, Songs, Playlists,
  Genres and Downloaded appear on the Music tab as the same tiles the
  search page shows, with a count where it is known: artists and albums
  from the loaded library, playlists including the lists on your devices,
  downloaded music; the old 78s shelf entry joins when its area is on.
- **Two installation guides point at the right address again**
  (Audiobookshelf moved its docs host, oPodSync moved its repository).

### Please try
- Start the build once and check that subscriptions, episode lists,
  listening positions, the listening log, statistics and your playlists
  are all still there.
- On the other device, start a book: it should appear in Continue on this
  device within a minute without leaving the app.
- Add a title to the same playlist on both devices: one list, no copy.
- A title removed from a playlist before this build may come back once;
  remove it again and it stays gone.
- Music albums stand in Listen Again only, never in Continue.

## v2.9.1 (Build 30), TestFlight

### Since Build 29
- **A book or a song starts and stays while the other device plays
  something else.** The standby mirror used to swap a session that was
  still waiting for the server against the other device's pointer, so a
  book never started while the iPad played a podcast. A session this
  device opened itself is its own from the first moment. Podcasts
  unchanged.
- **Log lines never carry a server address with credentials.** The cover
  trace names host and path only; feed addresses in the log are masked.
- **Next steps after the first start.** Once a server is connected or you
  start without one, a card shows what else you can attach and how to
  bring your listening history from Apple Podcasts, Overcast, AntennaPod,
  Pocket Casts or any OPML export, step by step with the other app's own
  menu names and with what each source carries. Connected areas are
  ticked, and where an area still needs a server, the projects' own
  installation guides are one tap away. The card returns at every start
  until you dismiss it; afterwards it lives under Settings, Next Steps.

### Please try
- Start a book or a song while the other device plays something else: it
  plays and stays. Podcasts unchanged.

## v2.9.1 (Build 29), TestFlight

Build 28 was never uploaded; everything since Build 27 ships here.

### Since Build 27
- **Shows you listen to without subscribing appear under Latest Episodes.**
  When you play an episode of a show to the end without subscribing, the
  show's newest episode joins Latest Episodes on Home and in the Podcasts
  tab for thirty days, marked "Not subscribed". A long press offers the
  subscription or takes the show out of the row. Nothing about this reaches
  your subscription list, gpodder, OPML exports, notifications or
  automatic downloads; the shows live on this device only.
- **Music skips shorter.** A song jumps ten seconds by default, a book or
  an episode still thirty. The width you pick in the player is remembered
  for music and for the spoken word separately, so a song never resets
  your audiobook habit. The lock screen follows.
- **Sleep timer: one clock for all three modes.** Minutes, end of chapter and
  end of track now share one tick; a paused player no longer rewrites the
  remaining time every second.
- **Every network request goes through one door.** Feeds, covers, catalog
  dumps, stream checks and server calls now share one place that sets the
  app's identity, raises plain http to https where it must, retries by one
  policy and logs every failure with its reason (the host, never a URL).
  A swallowed network error in the networking code is now counted and may
  only become rarer.
- **Playlist entries travel with their name and say why they cannot play.**
  Every entry of a playlist on your devices now carries its title, artist,
  length and (for free catalogs) its cover to the other device. Netlabel,
  archive.org, LibriVox and Gutenberg entries play there straight from the
  entry; a server title, a local file or an episode the other device does
  not have stays in the list with the reason instead of vanishing. A copy
  the merge keeps when both devices changed the same list is named after
  the device and the moment it came from and explains itself on its page.
  A new playlist never takes a name that is already in use.
- **The mini player says which device is playing.** "Playing on iPad: 1Q84"
  in one line instead of two shortened parts; the device's name travels
  with the claim.
- **An unfinished adoption no longer removes subscriptions.** While a device
  is still following the account's feeds, or one feed fails to load, the
  missing ones used to be read as unsubscribed and could vanish from the
  whole account. Now only your own unsubscribe removes a show; feeds not yet
  followed stay offered until they load. The sync history names removed
  shows. A subscription that an earlier build had frozen behind a tombstone
  with the same stamp heals by itself: the device that still holds it
  writes it back, the other device follows.
- **Continue rows follow every new entry at once.** A start on this
  device, a takeover from the other one, a position or subscription that
  arrives over iCloud, an import, a finish: Home, the Podcasts tab, the
  Music tab, the Books tab and the mini player update on the next frame,
  without a restart, a tab switch or a pull. Home ranks by the real moment
  across books, episodes and albums.
- **The import preview reports itself.** States that stayed out are split
  into "already known on this device" and "nothing to take over"; states no
  episode claimed are grouped by show, each with the reason the matching
  stopped and what the feed carries here.
- **A feed that could not be followed shows up with its reason.** When the
  other device follows a feed this device cannot load (login missing, feed
  gone, timeout, unreachable), the Podcasts tab lists it under "Not followed
  yet" with the reason and a retry, or a button into the login form, instead
  of failing silently on every sync. The sync history counts these feeds.
  Dismissing such a placeholder is a local choice: the other device keeps the
  show, and subscribing it again there brings it back here.

### Please try
- Import your podcasts on one device: the other device follows the shows by
  itself within a minute, listening states included.
- Unsubscribe on one device, the other follows.
- A feed that needs a login shows up as needing one; dismissing it there
  leaves the other device alone.
- Start something on one device: the other device's Start page follows
  within a minute, without a restart, and the newest entry sits first.
- Playlists travel with their titles and say why an entry cannot play here.
- The mini player names the device that plays.
- Songs skip ten seconds, books and episodes thirty.
- Play an episode of a show you do not subscribe to the end: its newest
  episode appears under Latest Episodes, marked "Not subscribed".
- The takeover test from Build 26 again: five switches with different titles,
  three with the same title, no jump after the start.

## v2.9.1 (Build 27), TestFlight

### Since Build 26
- **Podcast subscriptions travel over iCloud.** Subscribing on one device
  subscribes on the other, unsubscribing too; an import brings its shows
  along. A device with a podcast server (gpodder or Audiobookshelf podcasts)
  keeps the server as its truth and never applies the account's list, but
  still shares its own changes. Adopted shows are fetched one by one in the
  background, without automatic downloads or "new episode" notifications;
  the listening states already in the pot then apply.
- **Per-show settings travel completely.** The playback rate of a show now
  travels like inbox mode, notifications and the episode limit.
- The sync history counts subscriptions that arrived over iCloud, and the
  import preview counts them into the shared space.

## v2.9.1 (Build 26), TestFlight

The iCloud release: taking over playback between two devices is faster and
never plays on both, the shared pot is written far less often, and what
sync cannot do says so where you look.

### Fixed since Build 25
- **Takeover stops the other device.** The device that plays is now the one
  that gets paused, whatever the player happened to hold at that moment.
- **One account, one listener.** Playing on one device pauses the other,
  whatever plays there; the paused device names what took over. Two
  devices at once is what switching iCloud sync off is for.
- **Takeover starts at the last known stand, without catching up.** The
  claim carries the position, refreshed every ten seconds and on every
  jump; the taking-over device starts there and stays there. Up to about
  twenty seconds may be heard twice, a jump while listening never happens.
- **Catalogue books and sideloads start at the pot's stand** on the other
  device, like podcasts; every class whose stand travels asks the pot
  before it starts.
- **"Playing on another device" for every source.** Netlabels, radio and
  catalogue titles show the hint too, with the title from the other device.
- **The pot is written on occasions, not on echoes.** A foreign change is
  taken in and never answered with a write; while playing, the pot goes up
  at most once a minute, and at once on pause, stop, jump or a change of
  played state. Before: four whole-pot writes in 25 seconds.
- **Show tile counts no longer recompute every five seconds** while an
  episode plays.
- **Catalogue no longer indexes again after an update**: the popularity
  gatherer writes on the current stock instead of an old snapshot, and the
  daily delta says "Updating", not "Indexing n of n".
- **Funkwhale libraries load**: numeric ids on albums decode like every
  other id.
- **iCloud refusing writes is visible** in the sync history, and the import
  preview says how much of the shared space an import takes.

### Please try
- Start something on device A, then play it on device B: A stops, B starts
  near where A stood. Then the other way round. Then play something ELSE on
  B: A stops as well and names what B plays.
- Play a netlabel album or a radio station on A: B's mini bar names it.
- Watch the podcast tab while an episode plays: no flicker, counts stay.
- After this update: does a catalogue page say "Updating" or index again?

### Known
- Over iCloud the takeover still takes several seconds to arrive; a faster
  carrier is the next release.

## v2.9 (Build 25), TestFlight

307 commits since v2.8, the "bring your listening along" release: what other
podcast apps know about your shows and where you stopped comes into Mär, and
what Mär knows goes out again in a file any of them can read back.

### Import and export
- **Listening states from other apps.** One seam for every source, one
  matching ladder (GUID, enclosure, twin bridge, episode link, unambiguous
  title), one conflict rule: both sides with a moment, the newer wins;
  a source without a moment only fills gaps; a finished episode is never
  taken back. Every import shows a preview first and names what it could
  not match.
- **Overcast** (extended OPML), **AntennaPod** (exported database), **Pocket
  Casts** (your own account, email and password, one pass, nothing stored),
  **Apple Podcasts** (MTLibrary.sqlite, now on the same rule: the newer
  state wins, not the further one).
- **Export with listening states.** The OPML export mirrors the extended
  format, so a file of Mär's comes back complete; premium feeds stay out
  together with their states, and the dialog says what leaves before it does.
- **Known limits.** AntennaPod was accepted against a schema-built database,
  not an export of the real app. Pocket Casts needs an account with email and
  password; accounts signed in with Apple or Google have no password door.

### Catalogue and covers
- **Catalogue pages switch instantly**: the day's stock is indexed once
  instead of scanned eighteen times on the main thread, and a write path
  that called itself no longer crashes the page on the first visit of a day.
- **Cover cache works again**: the login token was part of the cache key and
  made file names too long to write; persistent covers for downloads survive
  offline; images fit or fill by one rule on every square surface.
- **Player tools follow the media**: a book, a podcast, a song and a live
  station each carry the tools that apply to them, by one rule.
- **Settings gear on tab roots only**, never on a pushed page.

### Fixed since Build 24
- **Show tiles count all unplayed episodes**, as Apple Podcasts and Pocket
  Casts do. Settings → Podcasts → "Count on show tiles" offers the older
  rule ("new since last played") and off. Existing devices show the total
  from this build on.
- **The count and the sections update at once** after listening or marking,
  not at the next restart.
- The import preview says "Heard at a known time" for sources that record
  when you listened.
- A Release build now refuses a dirty or unpushed tree, so every TestFlight
  build names its commit.
- **Imported listening states reach iCloud right away.** After an import
  nothing asked the sync to run, so a second device saw the states only
  after the first one was restarted. The sync log now says how big the
  shared pot is and whether the store accepted it.
- **"View source" on a netlabel track opened a 404**: the track's own
  address carried its index into the archive.org link. One place now cuts
  the archive identifier out of any catalogue id, for links and covers.
- The takeover log names every foreign claim it sees and what it decided,
  so a takeover that does not stop a device is no longer silent.
- **Server addresses that worked once travel to your other devices** and
  appear under the address field there, like any known address. Only the
  address, the service and the date travel; usernames, passwords and
  tokens never do, and the other device connects to nothing until you sign
  in there.

### Fixed since Build 23
- **Covers from feeds with cleartext image addresses** (relay.fm, the BBC)
  load again: image bytes leave through one door that raises `http://` to
  `https://`, the way feed addresses already were.
- **The media exception in App Transport Security was misspelt** and had
  never applied; it now carries the documented key, so cleartext streams
  and enclosures are exempt as intended.
- **Pocket Casts sign-in help**: accounts signed in with Apple or Google set
  a password on pocketcasts.com under "Forgot password"; the footer and the
  rejection message say so.
- The catalogue client no longer reaches into the view models for the
  day's stock; the caller hands it in (build hygiene for the source watch).

### Fixed since Build 22
- **A tap on the cover or the website link of a show page unsubscribed the
  show.** The header row held links and the subscription button without a
  borderless style, so a tap anywhere in the row fired every control in it.
  Each control now answers only to its own tap, and unsubscribing asks first.
- **This device's own export, imported straight back, adopts nothing.** The
  exchange format rounds sub-millisecond stamps up, which made a handful of
  states look newer than themselves; moments now compare on whole
  milliseconds. The import log names the reason for every adoption.
- **Import summary**: shows already followed count as "already subscribed",
  newly subscribed shows are listed by name, finished and in-progress states
  are shown apart.
- **Pocket Casts archive**: an archived episode counts as finished, heard or
  not; the mark is kept on this device and goes back out in the export as
  archived. Known limit: an export made on a second device does not carry
  it, because the mark does not sync.
- **Statistics**: imported states no longer count as listening time until
  the episode is heard here, and "Most Listened Shows" names the show
  instead of its key.
- The preview says "recorded when heard" only for sources that record it.

### Known in this build
- The Pocket Casts support export (for accounts signed in with Apple or
  Google) has no file entry; the "Forgot password" way replaces it.
- An export made on a second device does not carry "archived", because
  that mark does not sync.

## v2.8 (Build 19)

137 commits since v2.7, the "open shelf" release: Mär now brings a library of
its own. Free audiobooks, radio plays, netlabel music and old shellac records
are one tap away without owning a server, every row leads to a page that holds
the rest, and what the app knows about the rights of a recording it says
plainly instead of guessing.

### Security
- **Subscription store wipe race**: a cold background refresh could mutate the
  store *before* the disk load finished and wipe subscriptions. Now nothing
  mutates before `ensureLoaded()`, a guard blocks implausible mass removals,
  and a recovery path restores from the last good state.
- **OPML export leaves premium and token feeds out by default**: those URLs
  carry personal access links. The export says how many it withheld and offers
  the full export as an explicit second choice.

### Free catalogues
- **One area, "Free Audiobooks & Radio Plays"**, with a page per source:
  LibriVox, Internet Archive, Project Gutenberg, Old Time Radio, plus curated
  feed rows (public broadcasters, independent anthologies).
- **Genre shelves as the standard shape** wherever the axis actually carries:
  measured per source (Internet Archive 26 %, Old Time Radio 40 %, Jamendo
  93 % via tags). Where it does not, the source stays a browsable pool.
- **Shelves ask their own question**: each shelf queries the server with its
  own genre/subject clause and pages independently, instead of filtering the
  twelve visible preview tiles.
- **Rights are never guessed.** A recording without a licence field says
  "rights not stated by the source" with a question mark, not a green check.
  Public domain claimed by an uploader is labelled as claimed, not as derived.
- **Series bundles get show pages** with an episode list; Old Time Radio
  filenames are turned back into titles (date becomes "first aired", the
  administrative tail falls away), conservatively, and only when a date was
  actually recognised.
- **Daily rotation** through the popularity rows, so the shelf does not show
  the same twelve titles every morning.

### Rows and pages
- **Every row is a preview, and every preview has a page behind it.** Counted
  rows carry a chevron with their total; catalogue rows carry an entry chevron
  (their stock is measured, and a counting rule would hide the way in at
  12 of 12); fully curated feed rows carry none, because there is nothing
  more to show.
- **Sorting and filtering moved to the surfaces** they act on; the glass
  button in the tab header is gone. A filter that matches nothing now says so
  and stays reachable.

### Radio
- **Logos load by themselves** through a two-stage fallback (Wikidata P154,
  then the site's touch icon) behind a favicon quality gate.
- **A failure is not a finding**: a network error used to be stored as "this
  station has no logo" and kept for fourteen days, every logo disappeared.
  Only a cleanly completed no-hit is recorded now.
- **Regional rows** with a vote floor, parallel fan-out and per-row dedupe;
  the cold start paints the last known state in the first frame.

### Podcasts
- **Curated public-broadcaster entry** with a page by country; empty countries
  do not appear.
- **Pinchflat** as its own source: connect a server, mirror its channel list,
  keep it in its own group, and mark the origin ("YouTube") wherever a
  mirrored episode shows up outside that group.
- **Premium is one truth**: feed signal, credentials, token URLs and a manual
  mark all feed the same answer; mirrored feeds are never premium.
- **Rediscover for podcasts**, and background refresh fails fast instead of
  spinning for minutes without an end state.

### Music
- **Netlabels and 78 rpm records as positive shelves**, an inclusion list of
  genres, never an exclusion list.
- **Jamendo genre shelves** load server-side; the catalogue tap is
  data-driven: one track plays, several open the album page.
- **Shuffle** draws from the whole shelf, not from the visible twelve ,
  random sort *and* random page, because the sort alone is cached.

### Playlists
- **Mär playlists** hold ids from every source (server music, catalogue
  titles, podcast episodes), the second playlist type next to server
  playlists, which can only reference what the server owns.
- **"Add to playlist" wherever an item is operable**, including the player.
- **iCloud sync across your own devices**: merged per list, and the losing
  version is kept as a local copy instead of dropped.

### Downloads
- **Automatic download of new episodes per show** (it existed, three per run,
  from the day you switch it on) gained the three things it was missing: Wi-Fi
  as a *gate* rather than a warning, a cleanup that only ever touches what the
  automatism itself downloaded (a week after you finished them), and a visible
  reason when an episode cannot be fetched.

### Onboarding & settings
- **The first screen is the map of the areas**, not an Audiobookshelf login:
  one sentence about what Mär is, then each area with one line about what it
  needs. Four of the five need no account at all, and "start without a server"
  is the equal choice.
- **The same map is the sources overview in the settings**, which is also the
  way back to it.
- **One activation answer per source** instead of the same default repeated
  35 times across eleven files; a test keeps it that way.
- Global playback settings (skip interval, default speed, smart rewind) left
  the Audiobooks pill: they govern podcasts, music and radio too.

### Project
- **Licence**: GPL-3.0 with additional terms for app-store distribution, a
  name and artwork reservation, an EULA, and a licence header in every source
  file, with a test that keeps it there.
- **One identity to the outside world**: the app introduced itself to foreign
  servers under six hand-maintained user-agent strings, one of which named a
  private host. Now there is one, derived from the bundle version.

### Reliability
- **"Played" no longer depends on a duration that changes.** Shows with
  dynamically inserted ads report a different length per request; finished
  episodes reappeared as "3 minutes left" after every refresh. The mark now
  carries the duration it was written against.
- **Knowledge that only the store has survives a refresh**, provenance and
  measured length are classified as store facts instead of being restored
  field by field.
- **Xcode self-references at the root**: the synchronised group carries
  `path = Sources`, so the project file cannot inject them any more; a test
  fails loudly if it happens.
- Bundle hygiene: only what the app needs ships.
## v2.7.1 (Build 18)

- Fix: the podcast listening history page failed to compile in Release
  builds (API stuck inside a debug-only block), v2.7 could not be
  archived for TestFlight. No functional changes.

## v2.7 (Build 17)

160 commits since v2.6, the "reach everything" release: the app now drives
cars, speaks two music-server dialects, plays radio from your own region, and
survives hostile networks without ever inventing an empty library.

### Drive Mode & CarPlay
- **Drive mode**: a big-button full-screen player layout for the car mount ,
  enter/exit manually or automatically when a chosen car audio route connects
  (route matching, no new permissions); screen stays awake, dimmed overlay,
  Siri shortcut ("drive mode").
- **CarPlay**: audiobook tabs (Continue / Downloaded / Library), a Podcasts
  tab with the global Up-Next queue, and a Music tab when a music source is
  live; verified in the simulator (podcast chain incl. playback/skip); real
  cars need Apple's CarPlay entitlement.

### Music
- **Playlists**: create, rename, delete; add songs/albums from every context
  menu ("Add to Playlist", with a new-playlist flow); index-precise removal;
  full-size playlist cards with a real cover mosaic (unique per album).
- **Artists**: browse list with portraits, artist pages with top songs; a
  conservative, keyless portrait chain (MusicBrainz → Wikidata → Commons,
  1 req/s, opt-out in settings).
- **Music tab reordered**: playlist cards on top, a grouped library list
  (Artists · Albums · Songs · Playlists · Downloaded), then "Recently
  Played" / "Recently Added" shelves; a paged all-songs Titles list.
- **Continue listening for albums and playlists**, server bookmarks on
  Subsonic (cross-device), local fallback elsewhere; Home "Continue" shows
  music alongside books and episodes.
- **Jellyfin (beta)**: a second music backend behind the same provider
  surface (albums, artists, playlists, search, lyrics, favorites); active
  when it is the only configured music source. Verification against a real
  server is still open, treat it as beta.
- **Booksonic**: a Subsonic source can be declared "audiobooks", albums
  become books with chapters, progress and continue-listening included.
- **Genres**: a genre browse grid (server genres with counters, curated
  glyphs) as the sixth library entry; each genre opens its albums and a
  paged song list.
- **Top songs** on album/playlist pages (client-side ranking over server
  play counts); **lyrics** in the player (server first, LRCLIB fallback with
  cache and opt-out); shuffle from cards, pages and the whole library.
- **Search**: the music scope now shows Artists · Albums · Songs · Playlists
  sections and offers Albums/Songs/Playlists/Genres category tiles. Note:
  Subsonic matches per entity, searching an artist name lists the artist;
  albums/songs match on their own titles.

### Radio
- **National & regional discovery**: popular stations of your country, plus a
  state/region picker; codec/bitrate variants folded to one station with a
  quality picker on the station page and in the live player.
- **Station detail pages** (context menu, and via a tap on the live player's
  station title): facts (codec/bitrate/country/tags), website, quality
  picker, and similar stations; an ICY now-playing artwork lookup
  (MusicBrainz → Cover Art Archive, station logo as fallback).
- **Region picker curated**: community noise filtered, spelling variants
  merged (queries still hit every raw variant), sorted by station count,
  with a search field and an explicit country choice (your choice beats the
  device locale, no location access).

### Podcasts
- **Listen log**: a per-person listening history that survives unsubscribes
  and feed rotation (own file, tombstones, one-time backfill), now with a
  **History page** on the Podcasts tab (finished episodes, newest first;
  entries link back while the episode still resolves).
- **Transcripts**: episodes with a `podcast:transcript` tag (SRT/VTT/JSON,
  content-sniffed) get a synced transcript view in the player, live
  highlight, tap to seek.
- **Genre chips** in the podcast search (keyless iTunes genre charts) as a
  browse entry.
- **Text-only episodes** (no audio enclosure) are kept and marked instead of
  hidden, dimmed row, "Text only" badge, tap opens the show notes; they
  never enter queue, downloads, or auto-continue.
- **gpodder hardening**: device registration for stricter servers
  (PodFetch/Pinepods/Nextcloud), and an unreadable server response now
  surfaces as an error instead of silently reading as "0 subscriptions"
  (captive-portal protection; the mass-delete guard stays as second line).
- Feed parsing hardened against the real world: Podsync/`video` enclosures,
  relative URLs, duplicate GUIDs, exotic RFC-2822 dates, broken OPML now
  fails visibly instead of importing a partial list.

### App-wide
- **Full player → source pages**: tap the title/subtitle to jump to the book
  page, show page, or album page (player minimizes, playback continues);
  a context menu adds artist/episode targets.
- **The app restarts on the last selected tab**; a transiently unreachable
  server can no longer throw you off your tab (only a real settings toggle
  moves the selection).
- **Search**: first-open and first-query work moved off the main thread;
  opening the search from a pushed detail page works now (release gate).
- **Full-player bottom row reordered**: Up Next · Bookmarks · Lyrics ·
  Transcript · a "…" menu (Drive Mode, Mark Finished), and AirPlay solo,
  centered (the Apple position). Navigable titles carry a subtle chevron.
- **One card language**: playlist and music-continue cards share the exact
  Featured-card anatomy (details pill bottom-left, corner button
  bottom-right, tap plays); category tiles flattened app-wide.
- **Silent-error hardening**: broken server answers (captive portals, half
  JSON) now fail over mirrors or surface visibly instead of reading as an
  empty list; a corrupt local subscription store is preserved for recovery
  instead of being silently overwritten.
- Two-level source toggles (tab master + per-source), a disabled source
  makes zero network calls; large-title loss on tab switch damped
  (iOS 26 framework bug, FB18304716); many small fixes.

### Known open points (honest)
- iPad mini: a slight residual hitch at the bar collapse remains (damped, not
  cured); the profiling trail points at framework layout/text cost per grid
  row, a structural cut is planned (per-tab navigation stacks).
- The large-title damping is an accepted interim solution; the root fix
  arrives with the tab-structure rebuild.
- Jellyfin is beta until verified against a real server.
- The drive-mode hero cover and the reworked cards await the device pass;
  listening statistics are designed but deliberately not in this release.

## v2.6

Internet radio as a fourth media type, global full-page search, color-world
refresh, serverless onboarding, settings reorder + sync history, shared
follow grids, retry parity. (See git history for details.)
